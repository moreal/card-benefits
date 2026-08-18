import {
  createRouter,
  hashHistory,
  type RouterHistory,
  useNavigate,
} from "@solidjs/router";

import { CardDetailPage } from "~/pages/CardDetailPage";
import { CardsPage } from "~/pages/CardsPage";
import { ComparePage } from "~/pages/ComparePage";
import { PatternPage } from "~/pages/PatternPage";
import { RangePage } from "~/pages/RangePage";
import { ScenarioPage } from "~/pages/ScenarioPage";
import { StrategyPage } from "~/pages/StrategyPage";

/** Declarative redirect: navigate during setup (Solid Router 2 has no <Navigate>). */
function RedirectToPattern() {
  const navigate = useNavigate();
  navigate("/pattern", { replace: true });
  return null;
}

/** Hash history keeps the `#/pattern`-style URLs the app has always used. */
export function createAppRouter(history: RouterHistory = hashHistory()) {
  return createRouter({
    routes: [
      { path: "/", component: RedirectToPattern },
      { path: "/pattern", component: PatternPage },
      { path: "/cards", component: CardsPage },
      { path: "/cards/:id", component: CardDetailPage },
      { path: "/scenario", component: ScenarioPage },
      { path: "/compare", component: ComparePage },
      { path: "/range", component: RangePage },
      { path: "/strategy", component: StrategyPage },
      { path: "*404", component: RedirectToPattern },
    ],
    history,
  });
}
