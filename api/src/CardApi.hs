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
  , OptimizeRequest (..)
  , RangeRequest (..)
  ) where

import CardApi.Catalog
import CardEngine.Analyze.Range (RangeOptions (..), RangeParameter, analyzeRange1D, analyzeRange2D, defaultRangeOptions)
import CardEngine.Compare (ComparisonEnvironment (..), ComparisonMode (..), compareCards)
import CardEngine.Compile (Assumption, CompileOptions (..), compile)
import CardEngine.Compile.Error (CompileError (..), CompileErrorKind (..), SpecPath (..), errorCode, mkError)
import CardEngine.Core.Program (CoreProgram (..))
import CardEngine.Eval.Environment (EvalEnvironment, defaultEnvironment)
import CardEngine.Eval.Evaluate (evaluate, evaluateVerified)
import CardEngine.Optimize (OptimizationEnvironment (..), defaultOptimizationEnvironment, optimize)
import CardEngine.Provenance.Verify (ProvenanceIssue (..))
import CardEngine.Scenario.Generate (DemandChoice (..), Plan (..), baselinePlan, generateLedger, scenarioEnvironment, validateScenario)
import CardEngine.Scenario.Types (Scenario (..))
import CardEngine.Surface.Json (UnresolvedReason (..))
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
import Data.Text qualified as T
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

-- | @POST /compare@ body: cards (ids or inline specs), either a ledger (+
-- optional environment) or a scenario (inline, or a catalog @scenario_id@,
-- with optional @plan_overrides@), and the mode.
data CompareRequest = CompareRequest
  { cpqCards :: [CardRef]
  , cpqLedger :: Maybe Ledger
  , cpqEnvironment :: EvalEnvironment
  , cpqScenario :: Maybe Scenario
  , cpqScenarioId :: Maybe Text
  , cpqPlanOverrides :: [DemandChoice]
  , cpqMode :: ComparisonMode
  }

instance FromJSON CompareRequest where
  parseJSON = withObject "CompareRequest" $ \o ->
    CompareRequest
      <$> o .: "cards"
      <*> o .:? "ledger"
      <*> o .:? "environment" .!= defaultEnvironment
      <*> o .:? "scenario"
      <*> o .:? "scenario_id"
      <*> o .:? "plan_overrides" .!= []
      <*> o .:? "mode" .!= CompareExploratory

-- | @POST /optimize@ body: the owned portfolio (card ids or inline specs), a
-- scenario (inline or by id) whose @cards_owned@ must be in the portfolio,
-- and options.
data OptimizeRequest = OptimizeRequest
  { oqCards :: [CardRef]
  , oqScenario :: Maybe Scenario
  , oqScenarioId :: Maybe Text
  , oqVerifiedOnly :: Bool
  , oqMaxPlans :: Maybe Int
  }

instance FromJSON OptimizeRequest where
  parseJSON = withObject "OptimizeRequest" $ \o ->
    OptimizeRequest
      <$> o .: "cards"
      <*> o .:? "scenario"
      <*> o .:? "scenario_id"
      <*> o .:? "verified_only" .!= True
      <*> o .:? "max_plans"

-- | @POST /analyze/range@ body: cards, a scenario (inline or by id), the
-- x parameter, an optional y parameter (2D), and options.
data RangeRequest = RangeRequest
  { rqCards :: [CardRef]
  , rqScenario :: Maybe Scenario
  , rqScenarioId :: Maybe Text
  , rqX :: RangeParameter
  , rqY :: Maybe RangeParameter
  , rqOptions :: RangeOptions
  }

instance FromJSON RangeRequest where
  parseJSON = withObject "RangeRequest" $ \o ->
    RangeRequest
      <$> o .: "cards"
      <*> o .:? "scenario"
      <*> o .:? "scenario_id"
      <*> o .: "x"
      <*> o .:? "y"
      <*> o .:? "options" .!= defaultRangeOptions

-- | Application without catalogs (inline specs only).
app :: Application
app = appWithCatalog emptyCatalog emptyScenarioCatalog

appWithCatalog :: Catalog -> ScenarioCatalog -> Application
appWithCatalog catalog scenarios req respond = do
  body <- strictRequestBody req
  respond $ route catalog scenarios (requestMethod req) (pathInfo req) body

route :: Catalog -> ScenarioCatalog -> Method -> [Text] -> BL.ByteString -> Response
route catalog scenarios method path body
  | path == ["health"] = onlyGet (json status200 (object ["status" .= ("ok" :: Text)]))
  | path == ["version"] = onlyGet (json status200 versionInfo)
  | path == ["cards"] = onlyGet (json status200 (object ["cards" .= map cardSummary (Map.elems (catalogEntries catalog)), "engine" .= versionInfo]))
  | path == ["cards", "compile"] = onlyPost compileHandler
  | ["cards", cid] <- path = onlyGet (cardDetail (CardId cid))
  | path == ["evaluate"] = onlyPost evaluateHandler
  | path == ["compare"] = onlyPost compareHandler
  | path == ["optimize"] = onlyPost optimizeHandler
  | path == ["analyze", "range"] = onlyPost rangeHandler
  | path == ["scenarios"] = onlyGet (json status200 (object ["scenarios" .= [scenarioSummary sid p s | (sid, (p, s)) <- Map.toList (scenarioEntries scenarios)], "engine" .= versionInfo]))
  | ["scenarios", sid] <- path =
      onlyGet
        ( case lookupScenario sid scenarios of
            Nothing -> json status404 (object ["error" .= ("unknown_scenario" :: Text), "scenario_id" .= sid])
            Just (p, s) -> json status200 (object ["scenario_id" .= sid, "path" .= p, "scenario" .= s, "validation" .= validateScenario s, "engine" .= versionInfo])
        )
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
        , "needs_assumptions" .= needsAssumptions e
        , "unresolved" .= unresolvedOf e
        , "source_status" .= sourceStatus e
        , "provenance_issues" .= map issueJson (ceProvenanceIssues e)
        ]

    -- a card whose only compile errors are unresolved values compiles once the
    -- caller supplies assumptions for those paths
    needsAssumptions e = case ceProgram e of
      Left errs -> not (null errs) && all ((== "unresolved_source_value") . errorCode . ceKind) errs
      Right _ -> False
    unresolvedOf e = case ceProgram e of
      Left errs -> [object ["path" .= cePath er, "reason" .= reasonOf (ceKind er), "candidates" .= candidatesOf (ceKind er)] | er <- errs, errorCode (ceKind er) == "unresolved_source_value"]
      Right _ -> []
    reasonOf = \case
      UnresolvedSourceValue r -> urReason r
      _ -> ""
    candidatesOf = \case
      UnresolvedSourceValue r -> urCandidates r
      _ -> []

    -- "current" when every snapshot matches its recorded hash and every
    -- verified excerpt is found; "outdated_or_missing_source" otherwise
    sourceStatus e = if null (ceProvenanceIssues e) then "current" else "outdated_or_missing_source" :: Text
    issueJson i = object ["path" .= piPath i, "source_id" .= piSource i, "kind" .= T.pack (show (piKind i))]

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
              , "needs_assumptions" .= needsAssumptions e
              , "unresolved" .= unresolvedOf e
              , "source_status" .= sourceStatus e
              , "provenance_issues" .= map issueJson (ceProvenanceIssues e)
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

    scenarioSummary sid p s = object ["scenario_id" .= sid, "path" .= p, "description" .= snDescription s, "horizon" .= snHorizon s]

    compareHandler = case eitherDecode' body of
      Left err -> badRequest err
      Right cq -> case traverse resolveRef (cpqCards cq) of
        Left errs -> compileFailure errs
        Right programs -> case inputsFor cq of
          Left msg -> json status422 (object ["status" .= ("failed" :: Text), "error" .= object ["code" .= ("invalid_scenario" :: Text), "message" .= msg], "engine" .= versionInfo])
          Right (env, ledger) -> case compareCards (ComparisonEnvironment env (cpqMode cq)) programs ledger of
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

    optimizeHandler = case eitherDecode' body of
      Left err -> badRequest err
      Right oq -> case traverse resolveRef (oqCards oq) of
        Left errs -> compileFailure errs
        Right programs -> case scenarioFor (oqScenario oq) (oqScenarioId oq) of
          Left msg -> json status422 (object ["status" .= ("failed" :: Text), "error" .= object ["code" .= ("invalid_scenario" :: Text), "message" .= msg], "engine" .= versionInfo])
          Right s ->
            let oenv = defaultOptimizationEnvironment{oeVerifiedOnly = oqVerifiedOnly oq, oeMaxPlans = maybe (oeMaxPlans defaultOptimizationEnvironment) id (oqMaxPlans oq)}
             in case optimize oenv programs s of
                  Left optErr -> json status422 (object ["status" .= ("failed" :: Text), "error" .= optErr, "engine" .= versionInfo])
                  Right result ->
                    json
                      status200
                      ( object
                          [ "status" .= ("optimized" :: Text)
                          , "optimization" .= result
                          , "card_program_versions" .= [object ["card_id" .= cpCardId p, "version" .= cpVersion p] | p <- programs]
                          , "engine" .= versionInfo
                          ]
                      )

    rangeHandler = case eitherDecode' body of
      Left err -> badRequest err
      Right rq -> case traverse resolveRef (rqCards rq) of
        Left errs -> compileFailure errs
        Right programs -> case scenarioFor (rqScenario rq) (rqScenarioId rq) of
          Left msg -> json status422 (object ["status" .= ("failed" :: Text), "error" .= object ["code" .= ("invalid_scenario" :: Text), "message" .= msg], "engine" .= versionInfo])
          Right s ->
            let versions = [object ["card_id" .= cpCardId p, "version" .= cpVersion p] | p <- programs]
             in case rqY rq of
                  Nothing -> case analyzeRange1D (rqOptions rq) programs s (rqX rq) of
                    Left e -> json status422 (object ["status" .= ("failed" :: Text), "error" .= e, "engine" .= versionInfo])
                    Right r -> json status200 (object ["status" .= ("analyzed" :: Text), "dimensions" .= (1 :: Int), "range" .= r, "card_program_versions" .= versions, "engine" .= versionInfo])
                  Just py -> case analyzeRange2D (rqOptions rq) programs s (rqX rq) py of
                    Left e -> json status422 (object ["status" .= ("failed" :: Text), "error" .= e, "engine" .= versionInfo])
                    Right r -> json status200 (object ["status" .= ("analyzed" :: Text), "dimensions" .= (2 :: Int), "range" .= r, "card_program_versions" .= versions, "engine" .= versionInfo])

    scenarioFor :: Maybe Scenario -> Maybe Text -> Either Text Scenario
    scenarioFor inline sid = case (inline, sid) of
      (Just s, Nothing) -> Right s
      (Nothing, Just i) -> maybe (Left ("unknown scenario " <> i)) (Right . snd) (lookupScenario i scenarios)
      _ -> Left "provide exactly one of scenario, scenario_id"

    -- ledger + environment, from an explicit ledger or a generated scenario
    inputsFor :: CompareRequest -> Either Text (EvalEnvironment, Ledger)
    inputsFor cq = case (cpqLedger cq, cpqScenario cq, cpqScenarioId cq) of
      (Just l, Nothing, Nothing) -> Right (cpqEnvironment cq, l)
      (Nothing, Just s, Nothing) -> fromScenario cq s
      (Nothing, Nothing, Just sid) -> case lookupScenario sid scenarios of
        Nothing -> Left ("unknown scenario " <> sid)
        Just (_, s) -> fromScenario cq s
      _ -> Left "provide exactly one of ledger, scenario, scenario_id"
    fromScenario cq s =
      let overrides = Map.fromList [(dcDemand c, c) | c <- cpqPlanOverrides cq]
          plan = Plan [Map.findWithDefault c (dcDemand c) overrides | c <- planChoices (baselinePlan s)]
       in case generateLedger s plan of
            Left err -> Left (T.pack (show err))
            Right l -> Right (scenarioEnvironment s, l)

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
