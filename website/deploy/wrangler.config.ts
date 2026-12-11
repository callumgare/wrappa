// The assets cf builds into its Build Output: the site Scripts/build-website wrote.
import { defineWranglerConfig } from "wrangler/experimental-config";

export default defineWranglerConfig({
  assetsDirectory: "../dist",
});
