-- | Provenance verification helpers (ARCHITECTURE.md §25, §28): check that a
-- source snapshot matches its recorded hash and that every provenance
-- excerpt actually occurs in the snapshot. Pure; the caller supplies the
-- snapshot bytes.
module CardEngine.Provenance.Verify
  ( sha256Hex
  , contentHashOf
  , normalizeForMatch
  , stripHtml
  , excerptPresent
  , ProvenanceIssue (..)
  , ProvenanceIssueKind (..)
  , verifyCardProvenance
  , cardProvenance
  ) where

import CardEngine.Compile.Error (SpecPath (..), (/.))
import CardEngine.Surface.Types
import CardEngine.Types.Ids
import CardEngine.Types.Provenance
import Crypto.Hash.SHA256 qualified as SHA256
import Data.ByteString (ByteString)
import Data.ByteString.Base16 qualified as B16
import Data.Char (isSpace)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding (decodeUtf8, decodeUtf8With, encodeUtf8)
import Data.Text.Encoding.Error (lenientDecode)

sha256Hex :: ByteString -> Text
sha256Hex = decodeUtf8 . B16.encode . SHA256.hash

-- | The @content_hash@ form used in fixtures.
contentHashOf :: ByteString -> Text
contentHashOf bs = "sha256:" <> sha256Hex bs

-- | Remove tags, scripts, styles and decode the common entities. Good enough
-- for excerpt matching; not a general HTML parser.
stripHtml :: Text -> Text
stripHtml = entities . dropTags . dropBlock "script" . dropBlock "style"
  where
    dropBlock name t = case T.breakOn ("<" <> name) t of
      (before, rest)
        | T.null rest -> before
        | otherwise ->
            let (_, after) = T.breakOn ("</" <> name <> ">") rest
             in before <> " " <> dropBlock name (T.drop (T.length name + 3) after)
    dropTags t = case T.breakOn "<" t of
      (before, rest)
        | T.null rest -> before
        | otherwise ->
            let (_, after) = T.breakOn ">" rest
             in before <> " " <> dropTags (T.drop 1 after)
    entities =
      T.replace "&nbsp;" " "
        . T.replace "&#160;" " "
        . T.replace "&lt;" "<"
        . T.replace "&gt;" ">"
        . T.replace "&quot;" "\""
        . T.replace "&#39;" "'"
        . T.replace "&middot;" "·"
        . T.replace "&#40;" "("
        . T.replace "&#41;" ")"
        . T.replace "&amp;" "&"

-- | Whitespace-insensitive form (Korean text does not depend on spaces for
-- excerpt identity, and snapshots contain NBSPs and line wraps).
normalizeForMatch :: Text -> Text
normalizeForMatch = T.filter (not . isSpace) . T.replace "\160" ""

-- | Whether the excerpt occurs in the document (HTML stripped, whitespace ignored).
excerptPresent :: Text -> Text -> Bool
excerptPresent document excerpt =
  not (T.null e) && normalizeForMatch e `T.isInfixOf` normalizeForMatch (stripHtml document)
  where
    e = excerpt

data ProvenanceIssueKind
  = SourceHasNoSnapshot
  | SnapshotUnavailable
  | SnapshotHashMismatch Text Text
  | ExcerptMissing
  | ExcerptNotFound
  | ExcerptHashMismatch Text Text
  | StatusVerifiedWithoutSnapshot
  deriving stock (Eq, Show)

data ProvenanceIssue = ProvenanceIssue
  { piPath :: SpecPath
  , piSource :: SourceId
  , piKind :: ProvenanceIssueKind
  }
  deriving stock (Eq, Show)

-- | Every provenance entry in the card with its spec path.
cardProvenance :: SurfaceCard -> [(SpecPath, Provenance)]
cardProvenance c =
  [(SpecPath ["card"] /. "provenance", p) | p <- cmProvenance (scCard c)]
    <> [(SpecPath ["merchant_groups", unMerchantGroupId (smgId g)] /. "provenance", p) | g <- scMerchantGroups c, p <- smgProvenance g]
    <> [(SpecPath ["spend_metrics", unMetricId (smId m)] /. "provenance", p) | m <- scSpendMetrics c, p <- smProvenance m]
    <> [(SpecPath ["benefit_pools", unPoolId (spId pool)] /. "provenance", p) | pool <- scBenefitPools c, p <- spProvenance pool]
    <> [(SpecPath ["benefits", unRuleId (sbId b)] /. "provenance", p) | b <- scBenefits c, p <- sbProvenance b]
    <> [(SpecPath ["fees", unFeeId (sfId f)] /. "provenance", p) | f <- scFees c, p <- sfProvenance f]
    <> [(SpecPath ["unmodeled_clauses", ucId u] /. "provenance", p) | u <- scUnmodeledClauses c, p <- ucProvenance u]

-- | Check snapshot hashes and excerpts. @snapshots@ maps source ids to the
-- raw snapshot bytes the caller loaded from @snapshot_path@.
--
-- Rules:
--
-- * a source with a @content_hash@ must have a snapshot whose hash matches;
-- * a provenance entry marked @verified@ must point at a snapshotted source
--   and carry an @excerpt@ that occurs in the snapshot;
-- * an @excerpt_hash@, when present, must equal @sha256:<hex>@ of the excerpt.
verifyCardProvenance :: Map SourceId ByteString -> SurfaceCard -> [ProvenanceIssue]
verifyCardProvenance snapshots card = sourceIssues <> provIssues
  where
    sources = Map.fromList [(srcId s, s) | s <- scSources card]
    sourceIssues =
      [ ProvenanceIssue (SpecPath ["sources", unSourceId (srcId s)]) (srcId s) kind
      | s <- scSources card
      , Just declared <- [srcContentHash s]
      , kind <- case Map.lookup (srcId s) snapshots of
          Nothing -> [SnapshotUnavailable]
          Just bytes ->
            let actual = contentHashOf bytes
             in [SnapshotHashMismatch declared actual | actual /= declared]
      ]
    provIssues = concatMap check (cardProvenance card)
    check (path, p) =
      let sid = provSource p
          snapshotted = maybe False (isJust . srcContentHash) (Map.lookup sid sources)
          bytes = Map.lookup sid snapshots
          verified = provStatus p == ProvenanceVerified
          issue = ProvenanceIssue path sid
       in [issue StatusVerifiedWithoutSnapshot | verified, not snapshotted]
            <> [issue ExcerptMissing | verified, provExcerpt p == Nothing]
            <> [ issue ExcerptNotFound
               | verified
               , Just ex <- [provExcerpt p]
               , Just b <- [bytes]
               , not (excerptPresent (decodeUtf8With lenientDecode b) ex)
               ]
            <> [ issue (ExcerptHashMismatch declared actual)
               | Just ex <- [provExcerpt p]
               , Just declared <- [provExcerptHash p]
               , let actual = contentHashOf (encodeUtf8 ex)
               , actual /= declared
               ]
