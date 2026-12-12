import { defineConfig } from "rolldown";
import { minify } from "html-minifier-terser";

// Chunks that another chunk always imports dynamically as soon as it runs.
// Other dynamic imports only happen on some pages, so they are not preloaded.
const ALWAYS_IMPORTED = { main: ["mayu-ping"] };

// The chunks the browser needs after each chunk. The server names those of
// main in the page's response, so that they load while main does.
function chunkPreloads(chunks) {
  const byFileName = new Map(chunks.map((chunk) => [chunk.fileName, chunk]));

  const preloads = chunks.map((chunk) => {
    const found = new Set();
    const add = (fileName) => {
      if (fileName === chunk.fileName || found.has(fileName)) return;
      found.add(fileName);
      byFileName.get(fileName).imports.forEach(add);
    };

    chunk.imports.forEach(add);
    for (const name of ALWAYS_IMPORTED[chunk.name] ?? []) {
      const fileName = chunk.dynamicImports.find(
        (it) => byFileName.get(it)?.name === name,
      );
      if (!fileName) throw new Error(`${chunk.name} does not import ${name}`);
      add(fileName);
    }

    return [chunk.fileName, [...found]];
  });

  return Object.fromEntries(preloads.filter(([, found]) => found.length > 0));
}

function entriesJSON() {
  return {
    name: "entriesJSON",
    generateBundle(_outputOptions, bundle) {
      const chunks = Object.values(bundle).filter(
        (chunk) => chunk.type === "chunk",
      );
      const entries = Object.fromEntries(
        chunks
          // init is what a page loads, and main is what init loads next,
          // which the server tells the browser to fetch ahead of time.
          .filter((chunk) => chunk.isEntry || chunk.name === "main")
          .map((chunk) => [chunk.name, chunk.fileName]),
      );

      this.emitFile({
        type: "asset",
        fileName: "entries.json",
        source:
          JSON.stringify({ ...entries, preloads: chunkPreloads(chunks) }) +
          "\n",
      });
    },
  };
}

function minifyHTML(minifyOptions = {}) {
  return {
    name: "minifyHTML",
    async transform(code, id) {
      if (!id.endsWith(".html")) return;

      const minified = await minify(code, minifyOptions);

      return {
        code: `export default ${JSON.stringify(minified)};`,
        map: { mappings: "" },
        moduleType: "js",
      };
    },
  };
}

export default defineConfig({
  input: ["src/init.ts"],
  output: {
    dir: "dist/",
    cleanDir: true,
    format: "esm",
    entryFileNames: "[name]-[hash].js",
    // Custom elements are loaded on demand from their own directory.
    chunkFileNames: (chunk) =>
      chunk.facadeModuleId?.includes("custom-elements")
        ? "custom-elements/[name]-[hash].js"
        : "[name]-[hash].js",
    assetFileNames: "[name]-[hash][extname]",
    sourcemap: true,
    minify: true,
  },
  plugins: [
    minifyHTML({
      removeComments: true,
      collapseWhitespace: true,
      collapseBooleanAttributes: true,
      removeEmptyAttributes: true,
      minifyJS: true,
      minifyCSS: true,
    }),
    entriesJSON(),
  ],
});
