const fs = require("node:fs");
const path = require("node:path");

const root = path.resolve(__dirname, "..");
const dist = path.join(root, "dist");
for (const name of ["index.html", "css", "js"]) {
  fs.cpSync(path.join(root, name), path.join(dist, name), { recursive: true });
}
const url = process.env.SUPABASE_URL || "";
const anonKey = process.env.SUPABASE_ANON_KEY || "";
const jsConfig = `window.MEMORAMA_CONFIG = ${JSON.stringify({ url, anonKey })};\n`;
fs.writeFileSync(path.join(dist, "js", "config.js"), jsConfig, "utf8");

