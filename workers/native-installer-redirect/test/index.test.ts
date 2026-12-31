import { env, exports } from "cloudflare:workers";
import { afterEach, describe, expect, it } from "vitest";
import { installerNameFromIndex } from "../src/index";

const STABLE_URL =
  "https://repository.frostyard.org/isos/native/v1/snosi-installer-latest-x86-64.iso";
const HEALTH_URL = "https://repository.frostyard.org/isos/native/v1/healthz";
const INFO_URL = "https://repository.frostyard.org/isos/native/v1/installer-info.json";
const INDEX_KEY = "isos/native/v1/SHA256SUMS";
const INFO_KEY = "isos/native/v1/installer-info-data.json";
const VERSION = "20260717123456";
const ISO_NAME = `snosi-installer_${VERSION}_x86-64.iso`;
const ISO_KEY = `isos/native/v1/${ISO_NAME}`;
const HASH = "a".repeat(64);
const INFO_DATA = {
  iso_name: ISO_NAME,
  iso_version: VERSION,
  firn_version: "2:42.9~rc1-1+test1",
  snosi_commit: "b".repeat(40),
};
const { iso_name: _isoName, ...INFO_RESPONSE } = INFO_DATA;

async function clearBucket(): Promise<void> {
  let cursor: string | undefined;
  do {
    const page = await env.REPOSITORY.list({ cursor });
    if (page.objects.length > 0) await env.REPOSITORY.delete(page.objects.map(({ key }) => key));
    cursor = page.truncated ? page.cursor : undefined;
  } while (cursor);
}

async function putValidPublication(): Promise<void> {
  await env.REPOSITORY.put(INDEX_KEY, `${HASH}  ${ISO_NAME}\n`);
  await env.REPOSITORY.put(ISO_KEY, "fixture");
}

async function expectBodylessHead503(): Promise<void> {
  const response = await exports.default.fetch(STABLE_URL, { method: "HEAD" });

  expect(response.status).toBe(503);
  expect(response.headers.get("retry-after")).toBe("60");
  expect(response.headers.get("content-type")).toBe("text/plain; charset=utf-8");
  expect(response.headers.get("cache-control")).toBe("no-store, max-age=0");
  expect(await response.text()).toBe("");
}

afterEach(clearBucket);

describe("installerNameFromIndex", () => {
  it("selects the one installer entry among other valid entries", () => {
    const index = `${"b".repeat(64)}  release-notes.txt\n${HASH}  ${ISO_NAME}\n`;
    expect(installerNameFromIndex(index)).toBe(ISO_NAME);
  });

  it.each([
    ["an empty index", ""],
    ["a malformed hash", `xyz  ${ISO_NAME}\n`],
    ["non-canonical spacing", `${HASH} ${ISO_NAME}\n`],
    ["a carriage return", `${HASH}  ${ISO_NAME}\r\n`],
    ["no installer", `${HASH}  release-notes.txt\n`],
    ["multiple installers", `${HASH}  ${ISO_NAME}\n${"b".repeat(64)}  snosi-installer_20260718123456_x86-64.iso\n`],
  ])("rejects %s", (_description, index) => {
    expect(() => installerNameFromIndex(index)).toThrow();
  });
});

describe("native installer redirect", () => {
  it("redirects GET to the indexed immutable ISO without caching or requiring installer facts", async () => {
    await putValidPublication();

    const response = await exports.default.fetch(STABLE_URL, { redirect: "manual" });

    expect(response.status).toBe(302);
    expect(response.headers.get("location")).toBe(
      `https://repository.frostyard.org/isos/native/v1/${ISO_NAME}`,
    );
    expect(response.headers.get("cache-control")).toBe("no-store, max-age=0");
    expect(await response.text()).toBe("");
  });

  it("redirects HEAD and ignores query parameters", async () => {
    await putValidPublication();

    const response = await exports.default.fetch(`${STABLE_URL}?source=docs`, {
      method: "HEAD",
      redirect: "manual",
    });

    expect(response.status).toBe(302);
    expect(response.headers.get("location")).toBe(
      `https://repository.frostyard.org/isos/native/v1/${ISO_NAME}`,
    );
    expect(await response.text()).toBe("");
  });

  it("rejects unsupported methods", async () => {
    const response = await exports.default.fetch(STABLE_URL, {
      method: "POST",
    });

    expect(response.status).toBe(405);
    expect(response.headers.get("allow")).toBe("GET, HEAD");
    expect(response.headers.get("cache-control")).toBe("no-store, max-age=0");
    expect(await response.text()).toBe("Method not allowed\n");
  });

  it("rejects suffix paths caught by the route wildcard", async () => {
    const response = await exports.default.fetch(`${STABLE_URL}.backup`);
    expect(response.status).toBe(404);
    expect(await response.text()).toBe("Not found\n");
  });

  it("returns a bodyless 404 for HEAD suffix paths", async () => {
    const response = await exports.default.fetch(`${STABLE_URL}.backup`, {
      method: "HEAD",
    });

    expect(response.status).toBe(404);
    expect(response.headers.get("content-type")).toBe(
      "text/plain; charset=utf-8",
    );
    expect(response.headers.get("cache-control")).toBe("no-store, max-age=0");
    expect(await response.text()).toBe("");
  });

  it("returns 503 when the index is missing", async () => {
    const response = await exports.default.fetch(STABLE_URL);

    expect(response.status).toBe(503);
    expect(response.headers.get("retry-after")).toBe("60");
    expect(response.headers.get("cache-control")).toBe("no-store, max-age=0");
    await expectBodylessHead503();
  });

  it("returns 503 when the index is malformed", async () => {
    await env.REPOSITORY.put(INDEX_KEY, `not-a-hash  ${ISO_NAME}\n`);

    const response = await exports.default.fetch(STABLE_URL);
    expect(response.status).toBe(503);
    await expectBodylessHead503();
  });

  it("returns 503 when the index is oversized", async () => {
    await env.REPOSITORY.put(INDEX_KEY, "x".repeat(16 * 1024 + 1));

    const response = await exports.default.fetch(STABLE_URL);
    expect(response.status).toBe(503);
    await expectBodylessHead503();
  });

  it("returns 503 rather than redirecting to a missing object", async () => {
    await env.REPOSITORY.put(INDEX_KEY, `${HASH}  ${ISO_NAME}\n`);

    const response = await exports.default.fetch(STABLE_URL);
    expect(response.status).toBe(503);
    await expectBodylessHead503();
  });
});

describe("/healthz", () => {
  it("returns 200 ok when the redirect resolves, even without installer facts", async () => {
    await putValidPublication();

    const response = await exports.default.fetch(HEALTH_URL);

    expect(response.status).toBe(200);
    expect(response.headers.get("content-type")).toBe("application/json; charset=utf-8");
    expect(response.headers.get("cache-control")).toBe("no-store, max-age=0");
    expect(await response.json()).toEqual({ status: "ok" });
  });

  it("supports HEAD with a bodyless 200", async () => {
    await putValidPublication();

    const response = await exports.default.fetch(HEALTH_URL, { method: "HEAD" });

    expect(response.status).toBe(200);
    expect(await response.text()).toBe("");
  });

  it("returns 503 with a reason when the index is missing", async () => {
    const response = await exports.default.fetch(HEALTH_URL);

    expect(response.status).toBe(503);
    expect(response.headers.get("retry-after")).toBe("60");
    expect(await response.json()).toEqual({ status: "unhealthy", reason: "index_missing" });
  });

  it("returns 503 with a reason when the index is malformed", async () => {
    await env.REPOSITORY.put(INDEX_KEY, `not-a-hash  ${ISO_NAME}\n`);

    const response = await exports.default.fetch(HEALTH_URL);

    expect(response.status).toBe(503);
    expect(await response.json()).toEqual({ status: "unhealthy", reason: "malformed_index" });
  });

  it("returns 503 with a reason when the indexed ISO object is missing", async () => {
    await env.REPOSITORY.put(INDEX_KEY, `${HASH}  ${ISO_NAME}\n`);

    const response = await exports.default.fetch(HEALTH_URL);

    expect(response.status).toBe(503);
    expect(await response.json()).toEqual({
      status: "unhealthy",
      reason: "installer_object_missing",
    });
  });

  it("rejects unsupported methods", async () => {
    const response = await exports.default.fetch(HEALTH_URL, { method: "POST" });

    expect(response.status).toBe(405);
    expect(response.headers.get("allow")).toBe("GET, HEAD");
  });

  it("never redirects, unlike the stable installer path", async () => {
    await putValidPublication();

    const response = await exports.default.fetch(HEALTH_URL, { redirect: "manual" });

    expect(response.status).toBe(200);
    expect(response.headers.get("location")).toBeNull();
  });
});

describe("/installer-info.json", () => {
  it("follows the live index and never falls back to staged or previous facts", async () => {
    await putValidPublication();
    await env.REPOSITORY.put(INFO_KEY, JSON.stringify(INFO_DATA));
    const nextVersion = "20260718123456";
    const nextName = `snosi-installer_${nextVersion}_x86-64.iso`;
    const nextKey = `isos/native/v1/${nextName}`;
    const nextFacts = { ...INFO_DATA, iso_name: nextName, iso_version: nextVersion, firn_version: "43.0" };
    await env.REPOSITORY.put(nextKey, "fixture");
    await env.REPOSITORY.put(`isos/native/v1/.candidate/${nextVersion}/installer-info-data.json`, JSON.stringify(nextFacts));

    const before = await exports.default.fetch(INFO_URL);
    expect(before.status).toBe(200);
    expect(before.headers.get("content-type")).toBe("application/json; charset=utf-8");
    expect(before.headers.get("cache-control")).toBe("no-store, max-age=0");
    expect(await before.json()).toEqual(INFO_RESPONSE);

    // The new index is live, but the facts write has failed or not happened yet.
    await env.REPOSITORY.put(INDEX_KEY, `${HASH}  ${nextName}\n`);
    const stale = await exports.default.fetch(INFO_URL);
    expect(stale.status).toBe(503);
    expect(stale.headers.get("cache-control")).toBe("no-store, max-age=0");
    expect(await stale.json()).toEqual({ status: "unavailable", reason: "installer_metadata_invalid" });
    expect((await exports.default.fetch(HEALTH_URL)).status).toBe(200);
    const redirect = await exports.default.fetch(STABLE_URL, { redirect: "manual" });
    expect(redirect.status).toBe(302);
    expect(redirect.headers.get("location")).toBe(`https://repository.frostyard.org/${nextKey}`);

    await env.REPOSITORY.put(INFO_KEY, JSON.stringify(nextFacts));
    const after = await exports.default.fetch(INFO_URL);
    expect(after.status).toBe(200);
    expect(await after.json()).toEqual({ ...INFO_RESPONSE, iso_version: nextVersion, firn_version: "43.0" });
  });

  it("returns no-store 503 with no facts file, even for an ISO with legacy metadata", async () => {
    await putValidPublication();
    await env.REPOSITORY.put(ISO_KEY, "fixture", {
      customMetadata: { "iso-version": VERSION, "firn-version": "42.0", "snosi-commit": "b".repeat(40) },
    });
    const response = await exports.default.fetch(INFO_URL);
    expect(response.status).toBe(503);
    expect(response.headers.get("cache-control")).toBe("no-store, max-age=0");
    expect(await response.json()).toEqual({ status: "unavailable", reason: "installer_metadata_missing" });
  });

  it.each(Object.keys(INFO_DATA))("is unavailable if %s is missing", async (key) => {
    await putValidPublication();
    const facts: Record<string, string> = { ...INFO_DATA };
    delete facts[key];
    await env.REPOSITORY.put(INFO_KEY, JSON.stringify(facts));
    const response = await exports.default.fetch(INFO_URL);
    expect(response.status).toBe(503);
    expect(await response.json()).toEqual({ status: "unavailable", reason: "installer_metadata_invalid" });
  });

  it.each([
    ["broken JSON", "{"],
    ["a wrong name with the right version", JSON.stringify({ ...INFO_DATA, iso_name: `${ISO_NAME}.wrong` })],
    ["a wrong version with the right name", JSON.stringify({ ...INFO_DATA, iso_version: "20260717120000" })],
    ["an oversized file", "x".repeat(4097)],
  ])("refuses %s", async (_label, body) => {
    await putValidPublication();
    await env.REPOSITORY.put(INFO_KEY, body);
    const response = await exports.default.fetch(INFO_URL);
    expect(response.status).toBe(503);
    expect(await response.json()).toEqual({ status: "unavailable", reason: "installer_metadata_invalid" });
  });

  it("reports a missing indexed ISO, even with valid facts", async () => {
    await env.REPOSITORY.put(INDEX_KEY, `${HASH}  ${ISO_NAME}\n`);
    await env.REPOSITORY.put(INFO_KEY, JSON.stringify(INFO_DATA));
    const response = await exports.default.fetch(INFO_URL);
    expect(response.status).toBe(503);
    expect(await response.json()).toEqual({ status: "unavailable", reason: "installer_object_missing" });
  });

  it("supports HEAD and rejects POST", async () => {
    await putValidPublication();
    await env.REPOSITORY.put(INFO_KEY, JSON.stringify(INFO_DATA));
    const head = await exports.default.fetch(INFO_URL, { method: "HEAD" });
    expect(head.status).toBe(200);
    expect(await head.text()).toBe("");

    const post = await exports.default.fetch(INFO_URL, { method: "POST" });
    expect(post.status).toBe(405);
    expect(post.headers.get("allow")).toBe("GET, HEAD");
  });
});
