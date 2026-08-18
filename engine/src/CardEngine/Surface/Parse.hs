-- | Decoding Surface DSL documents from JSON or YAML text.
module CardEngine.Surface.Parse
  ( parseSurfaceJson
  , parseSurfaceYaml
  , parseSurfaceValue
  ) where

import CardEngine.Compile.Error (CompileError, CompileErrorKind (..), SpecPath (..), mkError)
import CardEngine.Surface.Types (SurfaceCard)
import Data.Aeson (Value, eitherDecode')
import Data.Aeson.Types (parseEither, parseJSON)
import Data.ByteString (ByteString)
import Data.ByteString.Lazy qualified as BL
import Data.Text qualified as T
import Data.Yaml qualified as Yaml

-- | Strict JSON decoding; any structural problem is a 'SurfaceParseError'
-- carrying aeson's path-annotated message.
parseSurfaceJson :: BL.ByteString -> Either CompileError SurfaceCard
parseSurfaceJson bs = case eitherDecode' bs of
  Left err -> Left (parseError (T.pack err))
  Right v -> parseSurfaceValue v

-- | YAML is decoded to a JSON value first, then parsed identically, so both
-- syntaxes share one schema.
parseSurfaceYaml :: ByteString -> Either CompileError SurfaceCard
parseSurfaceYaml bs = case Yaml.decodeEither' bs of
  Left err -> Left (parseError (T.pack (Yaml.prettyPrintParseException err)))
  Right v -> parseSurfaceValue v

parseSurfaceValue :: Value -> Either CompileError SurfaceCard
parseSurfaceValue v = case parseEither parseJSON v of
  Left err -> Left (parseError (T.pack err))
  Right card -> Right card

parseError :: T.Text -> CompileError
parseError = mkError (SpecPath []) . SurfaceParseError
