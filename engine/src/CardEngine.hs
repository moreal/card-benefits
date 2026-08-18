-- | Public entry point of the typed credit-card benefit engine.
--
-- Phase 0 only exposes version metadata; domain modules are added in later
-- phases (see ARCHITECTURE.md §42).
module CardEngine
  ( module CardEngine.Version
  ) where

import CardEngine.Version
