-- | Strict JSON helpers for the Surface DSL. The DSL is data, so unknown keys
-- are errors (they usually mean a typo or an unsupported construct), and
-- unresolved values are representable everywhere a material semantic value
-- is expected (ARCHITECTURE.md §24).
module CardEngine.Surface.Json
  ( Resolved (..)
  , UnresolvedReason (..)
  , resolvedToMaybe
  , strictObject
  , field
  , optField
  , optFieldDefault
  , listField
  , resolvedField
  , optResolvedField
  , unresolvedKey
  ) where

import Data.Aeson (FromJSON (..), Object, ToJSON (..), Value (..), object, (.=))
import Data.Aeson.Key (Key)
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KM
import Data.Aeson.Types (Parser, parseField, prependFailure, typeMismatch, (<?>))
import Data.Aeson.Types qualified as AT
import Data.List (intercalate)
import Data.Text (Text)
import Data.Text qualified as T

-- | Why an extraction could not determine a value.
data UnresolvedReason = UnresolvedReason
  { urReason :: Text
  , urCandidates :: [Text]
  }
  deriving stock (Eq, Show)

instance ToJSON UnresolvedReason where
  toJSON r = object ["unresolved" .= object ["reason" .= urReason r, "candidates" .= urCandidates r]]

-- | A material value that may be unresolved. Encoded as the value itself or
-- as @{ "unresolved": { "reason": "...", "candidates": [...] } }@.
data Resolved a
  = Resolved a
  | Unresolved UnresolvedReason
  deriving stock (Eq, Show, Functor, Foldable, Traversable)

resolvedToMaybe :: Resolved a -> Maybe a
resolvedToMaybe = \case
  Resolved a -> Just a
  Unresolved _ -> Nothing

unresolvedKey :: Key
unresolvedKey = "unresolved"

instance ToJSON a => ToJSON (Resolved a) where
  toJSON (Resolved a) = toJSON a
  toJSON (Unresolved r) = toJSON r

instance FromJSON a => FromJSON (Resolved a) where
  parseJSON v@(Object o)
    | Just u <- KM.lookup unresolvedKey o
    , KM.size o == 1 =
        Unresolved <$> parseUnresolved u
    | otherwise = Resolved <$> parseJSON v
  parseJSON v = Resolved <$> parseJSON v

parseUnresolved :: Value -> Parser UnresolvedReason
parseUnresolved = strictObject "unresolved" ["reason", "candidates"] $ \o ->
  UnresolvedReason <$> field o "reason" <*> optFieldDefault o "candidates" []

-- | Parse an object allowing only the listed keys.
strictObject :: String -> [Key] -> (Object -> Parser a) -> Value -> Parser a
strictObject name allowed k = \case
  Object o ->
    case filter (`notElem` allowed) (KM.keys o) of
      [] -> k o
      unknown ->
        fail
          ( name
              <> ": unknown key(s) "
              <> intercalate ", " (map (show . Key.toText) unknown)
              <> "; allowed keys are "
              <> intercalate ", " (map (T.unpack . Key.toText) allowed)
          )
  v -> typeMismatch name v

field :: FromJSON a => Object -> Key -> Parser a
field o k = parseField o k

optField :: FromJSON a => Object -> Key -> Parser (Maybe a)
optField o k = case KM.lookup k o of
  Nothing -> pure Nothing
  Just Null -> pure Nothing
  Just v -> Just <$> parseJSON v <?> AT.Key k

optFieldDefault :: FromJSON a => Object -> Key -> a -> Parser a
optFieldDefault o k d = maybe d id <$> optField o k

listField :: FromJSON a => Object -> Key -> Parser [a]
listField o k = optFieldDefault o k []

resolvedField :: FromJSON a => Object -> Key -> Parser (Resolved a)
resolvedField o k = prependFailure ("field " <> show (Key.toText k) <> ": ") (field o k)

optResolvedField :: FromJSON a => Object -> Key -> Parser (Maybe (Resolved a))
optResolvedField = optField
