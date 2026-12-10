#!/usr/bin/env node
// Uploads the Elixir package and its docs to Hex over Hex's HTTP API, the same requests `mix hex.publish` makes, so
// the step that holds HEX_API_KEY runs no Mix task and no dependency code: the package tarball (`mix hex.build`) and the
// docs tarball are built in earlier steps, before the key exists in the job.
//
//   node scripts/release/hex-upload.mjs package --tarball FILE
//   node scripts/release/hex-upload.mjs docs    --name NAME --version V --tarball FILE
//
// HEX_API_KEY comes from the environment. The paths are hex_core's (hex_api_release:publish/3) and the Hex client's
// (Hex.API.ReleaseDocs.publish/6): POST /api/packages/NAME/releases?replace=false with the package tarball, and
// POST /api/packages/NAME/releases/VERSION/docs with the gzipped docs tarball. A release is never replaced.

import { readFileSync } from "node:fs";
import { parseArgs } from "node:util";

export const HEX_API = "https://hex.pm/api";

const segment = (value) => encodeURIComponent(String(value));

/** The request for one upload: URL and init for fetch. Exported for the tests. */
export function hexRequest(kind, { name, version, body, key }) {
  if (!key) throw new Error("HEX_API_KEY is not set");
  if (!body?.length) throw new Error("the tarball is empty");
  const url =
    kind === "package"
      ? `${HEX_API}/packages/${segment(name)}/releases?replace=false`
      : `${HEX_API}/packages/${segment(name)}/releases/${segment(version)}/docs`;
  return {
    url,
    init: {
      method: "POST",
      redirect: "error",
      headers: {
        authorization: key,
        accept: "application/json",
        "content-type": "application/octet-stream",
        "content-length": String(body.length),
        "user-agent": "isent-elixir release (GitHub Actions)",
      },
      body,
    },
  };
}

/** Sends one upload and throws with Hex's answer unless it succeeded. */
export async function hexUpload(kind, options, { fetchImpl = fetch } = {}) {
  const { url, init } = hexRequest(kind, options);
  const response = await fetchImpl(url, init);
  const text = await response.text();
  if (!response.ok) {
    throw new Error(`Hex refused the ${kind} upload (HTTP ${response.status}): ${text.slice(0, 2000)}`);
  }
  return { status: response.status, url };
}

// The package tarball's metadata names the package; reading it would need an Erlang term parser, so the release job
// passes the name it built (the package step checks the version) and Hex checks the tarball against the URL.
async function main() {
  const [kind, ...rest] = process.argv.slice(2);
  if (kind !== "package" && kind !== "docs") {
    console.error("usage: hex-upload.mjs package|docs --tarball FILE [--name NAME] [--version V]");
    process.exit(2);
  }
  const { values } = parseArgs({
    args: rest,
    options: { tarball: { type: "string" }, name: { type: "string", default: "isent" }, version: { type: "string" } },
  });
  if (!values.tarball) throw new Error("--tarball is required");
  if (kind === "docs" && !values.version) throw new Error("--version is required for docs");
  const body = readFileSync(values.tarball);
  const { status, url } = await hexUpload(kind, {
    name: values.name,
    version: values.version,
    body,
    key: process.env.HEX_API_KEY,
  });
  console.log(`Hex accepted the ${kind} (HTTP ${status}): ${url.split("?")[0]}`);
}

if (import.meta.url === `file://${process.argv[1]}`) {
  main().catch((error) => {
    console.error(`::error::${error.message}`);
    process.exit(1);
  });
}
