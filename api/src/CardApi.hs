-- | WAI application exposing the engine over JSON (ARCHITECTURE.md §36).
--
-- The API performs no financial calculation itself and accepts no arbitrary
-- code or formulas: request bodies are Surface DSL data, ledgers,
-- environments, and assumptions.
module CardApi
  ( app
  , appWithCatalog
  , VersionInfo (..)
  , versionInfo
  , CompileRequest (..)
  , EvaluateRequest (..)
  , CompareRequest (..)
  ) where

import CardApi.Catalog
import CardEngine.Compare (ComparisonEnvironment (..), ComparisonMode (..), compareCards)
import CardEngine.Compile (Assumption, CompileOptions (..), compile)
import CardEngine.Compile.Error (CompileError, CompileErrorKind (..), SpecPath (..), mkError)
import CardEngine.Core.Program (CoreProgram (..))
import CardEngine.Eval.Environment (EvalEnvironment, defaultEnvironment)
import CardEngine.Eval.Evaluate (evaluate, evaluateVerified)
import CardEngine.Surface.Parse (parseSurfaceValue, parseSurfaceYaml)
import CardEngine.Surface.Types (CardMeta (..), SurfaceCard (..))
import CardEngine.Types.Ids (CardId (..))
import CardEngine.Types.Ledger (Ledger)
import CardEngine.Version
import Data.Aeson (FromJSON (..), ToJSON (..), Value (..), eitherDecode', encode, object, withObject, (.!=), (.:), (.:?), (.=))
import Data.Aeson.Types (typeMismatch)
import Data.ByteString.Lazy qualified as BL
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text.Encoding (encodeUtf8)
import Network.HTTP.Types (Method, Status, methodGet, methodPost, status200, status400, status404, status405, status422)
import Network.Wai (Application, Response, pathInfo, requestMethod, responseLBS, strictRequestBody)

-- | Version metadata returned by @GET /version@ and embedded in every result.
data VersionInfo = VersionInfo
  { viEngineVersion :: Text
  , viSurfaceDslVersion :: Int
  , viCoreSemanticsVersion :: Int
  , viCompilerVersion :: Text
  }
  deriving stock (Eq, Show)

instance ToJSON VersionInfo where
  toJSON v =
    object
      [ "engine_version" .= viEngineVersion v
      , "surface_dsl_version" .= viSurfaceDslVersion v
      , "core_semantics_version" .= viCoreSemanticsVersion v
      , "compiler_version" .= viCompilerVersion v
      ]

versionInfo :: VersionInfo
versionInfo =
  VersionInfo
    { viEngineVersion = engineVersion
    , viSurfaceDslVersion = surfaceDslVersion
    , viCoreSemanticsVersion = coreSemanticsVersion
    , viCompilerVersion = compilerVersion
    }

-- | @POST /cards/compile@ body: a Surface spec as JSON (@spec@) or YAML text
-- (@spec_yaml@), plus optional assumptions for unresolved paths.
data CompileRequest = CompileRequest
  { crSpec :: Maybe Value
  , crSpecYaml :: Maybe Text
  , crAssumptions :: [Assumption]
  }
  deriving stock (Show)

instance FromJSON CompileRequest where
  parseJSON = withObject "CompileRequest" $ \o ->
    CompileRequest <$> o .:? "spec" <*> o .:? "spec_yaml" <*> o .:? "assumptions" .!= []

data EvalMode = VerifiedMode | ExploratoryMode
  deriving stock (Eq, Show)

instance FromJSON EvalMode where
  parseJSON = \case
    String "verified" -> pure VerifiedMode
    String "exploratory" -> pure ExploratoryMode
    v -> typeMismatch "mode (verified | exploratory)" v

-- | @POST /evaluate@ body: a card (catalog @card_id@, or inline @spec@ /
-- @spec_yaml@), a ledger, an optional environment, optional assumptions, and
-- the mode. @verified@ refuses programs that are not verified.
data EvaluateRequest = EvaluateRequest
  { erCardId :: Maybe CardId
  , erSpec :: Maybe Value
  , erSpecYaml :: Maybe Text
  , erAssumptions :: [Assumption]
  , erLedger :: Ledger
  , erEnvironment :: EvalEnvironment
  , erMode :: EvalMode
  }

instance FromJSON EvaluateRequest where
  parseJSON = withObject "EvaluateRequest" $ \o ->
    EvaluateRequest
      <$> o .:? "card_id"
      <*> o .:? "spec"
      <*> o .:? "spec_yaml"
      <*> o .:? "assumptions" .!= []
      <*> o .: "ledger"
      <*> o .:? "environment" .!= defaultEnvironment
      <*> o .:? "mode" .!= ExploratoryMode

-- | One card in a comparison: a catalog id or an inline spec.
data CardRef = CardRef
  { cfCardId :: Maybe CardId
  , cfSpec :: Maybe Value
  , cfSpecYaml :: Maybe Text
  , cfAssumptions :: [Assumption]
  }

instance FromJSON CardRef where
  parseJSON v = case v of
    String cid -> pure (CardRef (Just (CardId cid)) Nothing Nothing [])
    _ -> flip (withObject "CardRef") v $ \o ->
      CardRef <$> o .:? "card_id" <*> o .:? "spec" <*> o .:? "spec_yaml" <*> o .:? "assumptions" .!= []

-- | @POST /compare@ body: cards (ids or inline specs), a ledger, an optional
-- environment, and the mode.
data CompareRequest = CompareRequest
  { cpqCards :: [CardRef]
  , cpqLedger :: Ledger
  , cpqEnvironment :: EvalEnvironment
  , cpqMode :: ComparisonMode
  }

instance FromJSON CompareRequest where
  parseJSON = withObject "CompareRequest" $ \o ->
    CompareRequest
      <$> o .: "cards"
      <*> o .: "ledger"
      <*> o .:? "environment" .!= defaultEnvironment
      <*> o .:? "mode" .!= CompareExploratory

-- | Application without a card catalog (inline specs only).
app :: Application
app = appWithCatalog emptyCatalog

appWithCatalog :: Catalog -> Application
appWithCatalog catalog req respond = do
  body <- strictRequestBody req
  respond $ route catalog (requestMethod req) (pathInfo req) body

route :: Catalog -> Method -> [Text] -> BL.ByteString -> Response
route catalog method path body
  | path == ["health"] = onlyGet (json status200 (object ["status" .= ("ok" :: Text)]))
  | path == ["version"] = onlyGet (json status200 versionInfo)
  | path == ["cards"] = onlyGet (json status200 (object ["cards" .= map cardSummary (Map.elems (catalogEntries catalog)), "engine" .= versionInfo]))
  | path == ["cards", "compile"] = onlyPost compileHandler
  | ["cards", cid] <- path = onlyGet (cardDetail (CardId cid))
  | path == ["evaluate"] = onlyPost evaluateHandler
  | path == ["compare"] = onlyPost compareHandler
  | otherwise = json status404 (object ["error" .= ("not_found" :: Text)])
  where
    onlyGet ok
      | method == methodGet = ok
      | otherwise = json status405 (object ["error" .= ("method_not_allowed" :: Text)])
    onlyPost ok
      | method == methodPost = ok
      | otherwise = json status405 (object ["error" .= ("method_not_allowed" :: Text)])

    cardSummary e =
      object
        [ "card_id" .= cmId (scCard (ceSurface e))
        , "display_name" .= cmDisplayName (scCard (ceSurface e))
        , "issuer" .= cmIssuer (scCard (ceSurface e))
        , "verification_status" .= either (const Nothing) (Just . cpStatus) (ceProgram e)
        , "card_program_version" .= either (const Nothing) (Just . cpVersion) (ceProgram e)
        , "compiled" .= either (const False) (const True) (ceProgram e)
        ]

    cardDetail cid = case lookupCard cid catalog of
      Nothing -> json status404 (object ["error" .= ("unknown_card" :: Text), "card_id" .= cid])
      Just e ->
        json
          status200
          ( object
              [ "card_id" .= cid
              , "surface" .= ceSurface e
              , "program" .= either (const Nothing) Just (ceProgram e)
              , "compile_errors" .= either id (const []) (ceProgram e)
              , "verification_status" .= either (const Nothing) (Just . cpStatus) (ceProgram e)
              , "engine" .= versionInfo
              ]
          )

    compileHandler = case eitherDecode' body of
      Left err -> badRequest err
      Right cr -> case loadSpec (crSpec cr) (crSpecYaml cr) of
        Left e -> compileFailure [e]
        Right spec -> case compile (CompileOptions (crAssumptions cr)) spec of
          Left errs -> compileFailure errs
          Right program ->
            json
              status200
              ( object
                  [ "status" .= ("compiled" :: Text)
                  , "verification_status" .= cpStatus program
                  , "program" .= program
                  , "card_program_version" .= cpVersion program
                  , "engine" .= versionInfo
                  ]
              )

    evaluateHandler = case eitherDecode' body of
      Left err -> badRequest err
      Right er -> case resolveProgram er of
        Left errs -> compileFailure errs
        Right program ->
          let run = if erMode er == VerifiedMode then evaluateVerified else evaluate
           in case run (erEnvironment er) program (erLedger er) of
                Left evalErr -> json status422 (object ["status" .= ("failed" :: Text), "error" .= evalErr, "engine" .= versionInfo])
                Right evaluation ->
                  json
                    status200
                    ( object
                        [ "status" .= ("evaluated" :: Text)
                        , "evaluation" .= evaluation
                        , "card_program_version" .= cpVersion program
                        , "engine" .= versionInfo
                        ]
                    )

    compareHandler = case eitherDecode' body of
      Left err -> badRequest err
      Right cq -> case traverse resolveRef (cpqCards cq) of
        Left errs -> compileFailure errs
        Right programs ->
          case compareCards (ComparisonEnvironment (cpqEnvironment cq) (cpqMode cq)) programs (cpqLedger cq) of
            Left cmpErr -> json status422 (object ["status" .= ("failed" :: Text), "error" .= cmpErr, "engine" .= versionInfo])
            Right result ->
              json
                status200
                ( object
                    [ "status" .= ("compared" :: Text)
                    , "comparison" .= result
                    , "card_program_versions" .= [object ["card_id" .= cpCardId p, "version" .= cpVersion p] | p <- programs]
                    , "engine" .= versionInfo
                    ]
                )

    resolveRef ref = resolveProgramFrom (cfCardId ref) (cfSpec ref) (cfSpecYaml ref) (cfAssumptions ref)

    resolveProgram er = resolveProgramFrom (erCardId er) (erSpec er) (erSpecYaml er) (erAssumptions er)

    resolveProgramFrom cardId spec specYaml assumptions = case (cardId, spec, specYaml) of
      (Just cid, Nothing, Nothing) -> case lookupCard cid catalog of
        Nothing -> Left [mkError (SpecPath ["card_id"]) (SurfaceParseError ("unknown card " <> unCardId cid))]
        Just e
          | null assumptions -> ceProgram e
          | otherwise -> compile (CompileOptions assumptions) (ceSurface e)
      (Nothing, s, y) -> either (Left . pure) (compile (CompileOptions assumptions)) (loadSpec s y)
      _ -> Left [mkError (SpecPath []) (SurfaceParseError "use either card_id or an inline spec, not both")]

    badRequest err = json status400 (object ["error" .= ("invalid_request" :: Text), "message" .= err])
    compileFailure :: [CompileError] -> Response
    compileFailure errs = json status422 (object ["status" .= ("failed" :: Text), "errors" .= errs, "engine" .= versionInfo])

loadSpec :: Maybe Value -> Maybe Text -> Either CompileError SurfaceCard
loadSpec spec yamlText = case (spec, yamlText) of
  (Just v, Nothing) -> parseSurfaceValue v
  (Nothing, Just y) -> parseSurfaceYaml (encodeUtf8 y)
  (Nothing, Nothing) -> Left (mkError (SpecPath []) (SurfaceParseError "request needs spec (JSON object) or spec_yaml (string)"))
  (Just _, Just _) -> Left (mkError (SpecPath []) (SurfaceParseError "request must not include both spec and spec_yaml"))

json :: ToJSON a => Status -> a -> Response
json status v =
  responseLBS status [("Content-Type", "application/json; charset=utf-8")] (encode v)
