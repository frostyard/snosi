const STABLE_PATH = "/isos/native/v1/snosi-installer-latest-x86-64.iso";
const HEALTH_PATH = "/isos/native/v1/healthz";
const INFO_PATH = "/isos/native/v1/installer-info.json";
const INDEX_KEY = "isos/native/v1/SHA256SUMS";
const ISO_KEY_PREFIX = "isos/native/v1/";
const PUBLIC_BASE = "https://repository.frostyard.org/isos/native/v1/";
const MAX_INDEX_BYTES = 16 * 1024;

const NO_STORE_HEADERS = {
  "Cache-Control": "no-store, max-age=0",
  Expires: "0",
};

const INDEX_LINE = /^([0-9a-f]{64})  (\S+)$/;
const INSTALLER_NAME = /^snosi-installer_([0-9]{14})_x86-64\.iso$/;
const FIRN_VERSION = /^[0-9][0-9A-Za-z.+:~-]*$/;
const SNOSI_COMMIT = /^[0-9a-f]{40}$/;

class ResolutionError extends Error {
  constructor(readonly code: string) {
    super(code);
  }
}

export function installerNameFromIndex(index: string): string {
  const matches: string[] = [];

  for (const line of index.split("\n")) {
    if (line === "") continue;

    const entry = INDEX_LINE.exec(line);
    if (!entry) throw new ResolutionError("malformed_index");

    const name = entry[2];
    if (INSTALLER_NAME.test(name)) matches.push(name);
  }

  if (matches.length === 0) throw new ResolutionError("installer_missing");
  if (matches.length !== 1) throw new ResolutionError("installer_ambiguous");
  return matches[0];
}

function plainResponse(request: Request, body: string, status: number, headers: HeadersInit = {}): Response {
  return new Response(request.method === "HEAD" ? null : body, {
    status,
    headers: {
      ...NO_STORE_HEADERS,
      "Content-Type": "text/plain; charset=utf-8",
      ...headers,
    },
  });
}

function jsonResponse(request: Request, body: unknown, status: number, headers: HeadersInit = {}): Response {
  return new Response(request.method === "HEAD" ? null : JSON.stringify(body), {
    status,
    headers: {
      ...NO_STORE_HEADERS,
      "Content-Type": "application/json; charset=utf-8",
      ...headers,
    },
  });
}

// Resolves the currently-published installer name and confirms the ISO
// object it names actually exists in R2. This is the one dependency
// (`env.REPOSITORY`) required to serve the stable redirect, so both the
// redirect handler and the /healthz probe below share this exact check —
// health must fail whenever the redirect itself would fail.
async function resolveInstaller(env: Env): Promise<{ name: string; object: R2Object }> {
  const indexObject = await env.REPOSITORY.get(INDEX_KEY);
  if (!indexObject) throw new ResolutionError("index_missing");
  if (indexObject.size > MAX_INDEX_BYTES) throw new ResolutionError("index_oversized");

  const name = installerNameFromIndex(await indexObject.text());
  const object = await env.REPOSITORY.head(`${ISO_KEY_PREFIX}${name}`);
  if (!object) throw new ResolutionError("installer_object_missing");
  return { name, object };
}

function installerInfo(name: string, object: R2Object) {
  const iso_version = object.customMetadata?.["iso-version"];
  const firn_version = object.customMetadata?.["firn-version"];
  const snosi_commit = object.customMetadata?.["snosi-commit"];
  if (!iso_version || !firn_version || !snosi_commit) {
    throw new ResolutionError("installer_metadata_missing");
  }
  if (iso_version !== INSTALLER_NAME.exec(name)?.[1] ||
      !FIRN_VERSION.test(firn_version) || !SNOSI_COMMIT.test(snosi_commit)) {
    throw new ResolutionError("installer_metadata_invalid");
  }
  return { iso_version, firn_version, snosi_commit };
}

export default {
  async fetch(request, env): Promise<Response> {
    const url = new URL(request.url);

    if (url.pathname === INFO_PATH) {
      if (request.method !== "GET" && request.method !== "HEAD") {
        return jsonResponse(request, { reason: "method_not_allowed" }, 405, { Allow: "GET, HEAD" });
      }

      try {
        const { name, object } = await resolveInstaller(env);
        return jsonResponse(request, installerInfo(name, object), 200);
      } catch (error) {
        const code = error instanceof ResolutionError ? error.code : "r2_failure";
        return jsonResponse(request, { status: "unavailable", reason: code }, 503, {
          "Retry-After": "60",
        });
      }
    }

    if (url.pathname === HEALTH_PATH) {
      if (request.method !== "GET" && request.method !== "HEAD") {
        return plainResponse(request, "Method not allowed\n", 405, { Allow: "GET, HEAD" });
      }

      try {
        await resolveInstaller(env);
        return jsonResponse(request, { status: "ok" }, 200);
      } catch (error) {
        const code = error instanceof ResolutionError ? error.code : "r2_failure";
        console.error(JSON.stringify({ event: "installer_redirect_unhealthy", code }));
        return jsonResponse(request, { status: "unhealthy", reason: code }, 503, {
          "Retry-After": "60",
        });
      }
    }

    if (url.pathname !== STABLE_PATH) {
      return plainResponse(request, "Not found\n", 404);
    }

    if (request.method !== "GET" && request.method !== "HEAD") {
      return plainResponse(request, "Method not allowed\n", 405, { Allow: "GET, HEAD" });
    }

    try {
      const { name } = await resolveInstaller(env);

      return new Response(null, {
        status: 302,
        headers: {
          ...NO_STORE_HEADERS,
          Location: new URL(name, PUBLIC_BASE).href,
        },
      });
    } catch (error) {
      const code = error instanceof ResolutionError ? error.code : "r2_failure";
      console.error(JSON.stringify({ event: "installer_redirect_failed", code }));
      return plainResponse(request, "Installer download is temporarily unavailable\n", 503, {
        "Retry-After": "60",
      });
    }
  },
} satisfies ExportedHandler<Env>;
