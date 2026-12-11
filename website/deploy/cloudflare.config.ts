// How Cloudflare serves the site: website/dist/, built by Scripts/build-website, as an
// assets-only Worker on wrappa.cals.cafe (docs/documentation-tooling.md § "Deploying").
// A folder of its own, so cf never takes website/ for an Astro app to serve itself.
import { defineConfig } from "cf/config";

export default defineConfig({
  worker: {
    name: "wrappa-website",
    compatibilityDate: "2026-12-12",
    assets: {
      notFoundHandling: "404-page",
    },
    domains: ["wrappa.cals.cafe"],
  },
});
