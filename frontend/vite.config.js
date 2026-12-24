import { defineConfig } from "vite";
import { resolve } from "node:path";
import { readFileSync } from "node:fs";

export default defineConfig({
  esbuild: { jsx: "automatic" },
  define: { "process.env.NODE_ENV": JSON.stringify("production") },
  plugins: [
    {
      name: "bundle-licenses",
      generateBundle() {
        const packages = ["react", "react-dom", "scheduler"];
        const source = packages
          .map(
            (name) =>
              `--- ${name} ---\n${readFileSync(resolve(import.meta.dirname, `node_modules/${name}/LICENSE`), "utf8")}`,
          )
          .join("\n\n");
        this.emitFile({
          type: "asset",
          fileName: "third-party-licenses.txt",
          source,
        });
      },
    },
  ],
  build: {
    outDir: resolve(import.meta.dirname, "../internal/web/static/react"),
    emptyOutDir: true,
    minify: "esbuild",
    lib: {
      entry: resolve(import.meta.dirname, "src/overview.jsx"),
      name: "KinisiOverview",
      formats: ["iife"],
      fileName: () => "overview.js",
    },
  },
});
