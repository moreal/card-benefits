-- | Source provenance and verification status (ARCHITECTURE.md §25, §28).
module CardEngine.Types.Provenance
  ( SourceRef (..)
  , ProvenanceStatus (..)
  , Provenance (..)
  , VerificationStatus (..)
  ) where

import CardEngine.Types.Ids (SourceId)
import Data.Aeson
  ( FromJSON (..)
  , ToJSON (..)
  , Value (..)
  , object
  , withObject
  , (.!=)
  , (.:)
  , (.:?)
  , (.=)
  )
import Data.Aeson.Types (typeMismatch)
import Data.Text (Text)
import Data.Time (UTCTime)

-- | Reference to a source snapshot. A source counts as *snapshotted* only when
-- it carries a content hash and fetch time; a bare URL is not provenance.
data SourceRef = SourceRef
  { srcId :: SourceId
  , srcUrl :: Text
  , srcFetchedAt :: Maybe UTCTime
  , srcContentHash :: Maybe Text
  , srcSnapshotPath :: Maybe FilePath
  , srcContentType :: Maybe Text
  , srcNote :: Maybe Text
  }
  deriving stock (Eq, Show)

instance ToJSON SourceRef where
  toJSON s =
    object
      [ "id" .= srcId s
      , "url" .= srcUrl s
      , "fetched_at" .= srcFetchedAt s
      , "content_hash" .= srcContentHash s
      , "snapshot_path" .= srcSnapshotPath s
      , "content_type" .= srcContentType s
      , "note" .= srcNote s
      ]

instance FromJSON SourceRef where
  parseJSON = withObject "SourceRef" $ \o ->
    SourceRef
      <$> o .: "id"
      <*> o .: "url"
      <*> o .:? "fetched_at"
      <*> o .:? "content_hash"
      <*> o .:? "snapshot_path"
      <*> o .:? "content_type"
      <*> o .:? "note"

-- | Whether a human (or the coding agent acting as reviewer) has confirmed
-- the locator against the snapshot.
data ProvenanceStatus
  = ProvenanceVerified
  | ProvenanceUnverified
  deriving stock (Eq, Ord, Show, Enum, Bounded)

instance ToJSON ProvenanceStatus where
  toJSON = \case
    ProvenanceVerified -> "verified"
    ProvenanceUnverified -> "unverified"

instance FromJSON ProvenanceStatus where
  parseJSON = \case
    String "verified" -> pure ProvenanceVerified
    String "unverified" -> pure ProvenanceUnverified
    v -> typeMismatch "ProvenanceStatus (verified | unverified)" v

data Provenance = Provenance
  { provSource :: SourceId
  , provLocator :: Text
  -- ^ Where in the source: a heading path, CSS selector, page/line, or quote.
  , provExcerpt :: Maybe Text
  , provExcerptHash :: Maybe Text
  , provStatus :: ProvenanceStatus
  }
  deriving stock (Eq, Show)

instance ToJSON Provenance where
  toJSON p =
    object
      [ "source_id" .= provSource p
      , "locator" .= provLocator p
      , "excerpt" .= provExcerpt p
      , "excerpt_hash" .= provExcerptHash p
      , "status" .= provStatus p
      ]

instance FromJSON Provenance where
  parseJSON = withObject "Provenance" $ \o ->
    Provenance
      <$> o .: "source_id"
      <*> o .: "locator"
      <*> o .:? "excerpt"
      <*> o .:? "excerpt_hash"
      <*> o .:? "status" .!= ProvenanceUnverified

-- | Verification state of a compiled card program (ARCHITECTURE.md §24, §47).
data VerificationStatus
  = -- | Compiles, no assumptions, every material rule has verified provenance
    -- against a snapshotted source.
    Verified
  | -- | Compiles without assumptions, but some provenance is missing,
    -- unverified, or points at a source without a snapshot hash.
    UnverifiedProvenance
  | -- | Compiled only because the caller supplied assumptions for
    -- unresolved semantics; every assumption is echoed in traces.
    AssumptionBased
  deriving stock (Eq, Ord, Show, Enum, Bounded)

instance ToJSON VerificationStatus where
  toJSON = \case
    Verified -> "verified"
    UnverifiedProvenance -> "unverified_provenance"
    AssumptionBased -> "assumption_based"

instance FromJSON VerificationStatus where
  parseJSON = \case
    String "verified" -> pure Verified
    String "unverified_provenance" -> pure UnverifiedProvenance
    String "assumption_based" -> pure AssumptionBased
    v -> typeMismatch "VerificationStatus" v
