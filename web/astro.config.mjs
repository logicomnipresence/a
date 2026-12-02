import { defineConfig } from "astro/config";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  site: "https://a.logicomnipresence.com",
  output: "static",
  trailingSlash: "never",
  i18n: {
    defaultLocale: "en",
    locales: ["en", "es", "fr", "it", "ja", "zh-hans"],
    routing: {
      prefixDefaultLocale: false,
    },
  },
  devToolbar: {
    enabled: false,
  },
  vite: {
    plugins: [tailwindcss()],
  },
});
