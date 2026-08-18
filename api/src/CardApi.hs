-- | WAI application exposing the engine over JSON.
--
-- Phase 0 exposes only health and version endpoints. Domain endpoints
-- (@POST /cards/compile@, @POST /evaluate@, ...) are added once the
-- corresponding engine phases exist (ARCHITECTURE.md §36).
module CardApi
  ( app
  , VersionInfo (..)
  , versionInfo
  ) where

import CardEngine.Version
import Data.Aeson (ToJSON (..), encode, object, (.=))
import Data.Text (Text)
import Network.HTTP.Types (Method, Status, methodGet, status200, status404, status405)
import Network.Wai (Application, Response, pathInfo, requestMethod, responseLBS)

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

app :: Application
app req respond = respond $ route (requestMethod req) (pathInfo req)

route :: Method -> [Text] -> Response
route method path
  | path == ["health"] = onlyGet (json status200 (object ["status" .= ("ok" :: Text)]))
  | path == ["version"] = onlyGet (json status200 versionInfo)
  | otherwise = json status404 (object ["error" .= ("not_found" :: Text)])
  where
    onlyGet ok
      | method == methodGet = ok
      | otherwise = json status405 (object ["error" .= ("method_not_allowed" :: Text)])

json :: ToJSON a => Status -> a -> Response
json status body =
  responseLBS status [("Content-Type", "application/json; charset=utf-8")] (encode body)
