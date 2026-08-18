-- | WAI application exposing the engine over JSON (ARCHITECTURE.md §36).
--
-- The API performs no financial calculation itself and accepts no arbitrary
-- code or formulas: request bodies are Surface DSL data plus assumptions.
module CardApi
  ( app
  , VersionInfo (..)
  , versionInfo
  , CompileRequest (..)
  ) where

import CardEngine.Compile (Assumption, CompileOptions (..), compile)
import CardEngine.Compile.Error (CompileError, CompileErrorKind (..), SpecPath (..), mkError)
import CardEngine.Core.Program (CoreProgram (..))
import CardEngine.Surface.Parse (parseSurfaceValue, parseSurfaceYaml)
import CardEngine.Surface.Types (SurfaceCard)
import CardEngine.Version
import Data.Aeson (FromJSON (..), ToJSON (..), Value, eitherDecode', encode, object, withObject, (.!=), (.:?), (.=))
import Data.ByteString.Lazy qualified as BL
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

app :: Application
app req respond = do
  body <- strictRequestBody req
  respond $ route (requestMethod req) (pathInfo req) body

route :: Method -> [Text] -> BL.ByteString -> Response
route method path body
  | path == ["health"] = onlyGet (json status200 (object ["status" .= ("ok" :: Text)]))
  | path == ["version"] = onlyGet (json status200 versionInfo)
  | path == ["cards", "compile"] = onlyPost compileHandler
  | otherwise = json status404 (object ["error" .= ("not_found" :: Text)])
  where
    onlyGet ok
      | method == methodGet = ok
      | otherwise = json status405 (object ["error" .= ("method_not_allowed" :: Text)])
    onlyPost ok
      | method == methodPost = ok
      | otherwise = json status405 (object ["error" .= ("method_not_allowed" :: Text)])

    compileHandler = case eitherDecode' body of
      Left err -> json status400 (object ["error" .= ("invalid_request" :: Text), "message" .= err])
      Right cr -> case loadSpec cr of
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

    compileFailure :: [CompileError] -> Response
    compileFailure errs = json status422 (object ["status" .= ("failed" :: Text), "errors" .= errs, "engine" .= versionInfo])

loadSpec :: CompileRequest -> Either CompileError SurfaceCard
loadSpec cr = case (crSpec cr, crSpecYaml cr) of
  (Just v, Nothing) -> parseSurfaceValue v
  (Nothing, Just y) -> parseSurfaceYaml (encodeUtf8 y)
  (Nothing, Nothing) -> Left (mkError (SpecPath []) (SurfaceParseError "request needs spec (JSON object) or spec_yaml (string)"))
  (Just _, Just _) -> Left (mkError (SpecPath []) (SurfaceParseError "request must not include both spec and spec_yaml"))

json :: ToJSON a => Status -> a -> Response
json status v =
  responseLBS status [("Content-Type", "application/json; charset=utf-8")] (encode v)
