#!/usr/bin/env bun
//
// Pin a published GitHub release into nix/<package>/release.json so the
// flake's prebuilt package (nix/<package>/package-bin.nix) fetches that
// release's assets with fixed hashes. Reads the release's SHA256SUMS.txt and
// converts every entry to the SRI form Nix's fetchurl consumes.
//
// The release lives in this (private) fork, built by
// the .github/workflows/build-*.yml workflows. Its tag selects the package:
// `omp-vX.Y.Z` is OMP, `workmux-vX.Y.Z` is workmux, `unpoller-vX.Y.Z` is
// unpoller. A rebuild of the same version is tagged `-r1`, `-r2`, … after it,
// because a published release is immutable.
// Private release assets are only downloadable through the REST API by asset
// id, so the pin records `repo` and each asset's `id` next to its hash, and
// nix/fetch-release-asset.nix fetches
// https://api.github.com/repos/<repo>/releases/assets/<id> with a token.
//
// Usage:
//   bun scripts/nix-pin-release.ts [<fork-tag>]   # default: latest stable OMP release
//   GITHUB_TOKEN (or GH_TOKEN) authenticates the API calls; falls back to
//   `gh auth token`. OMP_REPO=owner/repo overrides the repository.
//
// release-publish.yml runs this after publishing a fork release and commits the
// result; run it by hand only when that job could not push.

import * as path from "node:path";

const REPO = process.env.OMP_REPO ?? "1Jo1/nix-builder";

export type PackageName = "omp" | "workmux" | "unpoller";

/** A release that must carry exactly `expected`, nothing less and nothing else. */
function exactAssets(expected: string[]): (tag: string, names: string[]) => void {
	return (tag, names) => {
		const missing = expected.filter(name => !names.includes(name));
		if (missing.length > 0) throw new Error(`release ${tag} is missing assets: ${missing.join(", ")}`);
		const extra = names.filter(name => !expected.includes(name));
		if (extra.length > 0) throw new Error(`release ${tag} carries unexpected assets: ${extra.join(", ")}`);
	};
}

/** What a release of each package must carry for its package-bin.nix. */
const PACKAGE_RULES: Record<PackageName, (tag: string, names: string[]) => void> = {
	omp(tag, names) {
		// LICENSE and notices are installed on every system; binaries are per system.
		const missing = ["LICENSE", "THIRD-PARTY-NOTICES.txt"].filter(name => !names.includes(name));
		if (missing.length > 0) throw new Error(`release ${tag} is missing assets: ${missing.join(", ")}`);
		if (!names.some(name => name.startsWith("omp-"))) throw new Error(`release ${tag} ships no omp-* binary`);
	},
	workmux: exactAssets(["LICENSE", "workmux-linux-x64"]),
	unpoller: exactAssets(["LICENSE", "unpoller-linux-x64"]),
};

/** Splits a fork release tag into the package it belongs to and its version. */
export function parseReleaseTag(tag: string): { packageName: PackageName; version: string } {
	const match = /^(omp|workmux|unpoller)-v(\d+\.\d+\.\d+)(?:-r[1-9]\d*)?$/.exec(tag);
	if (!match) throw new Error(`expected a stable release tag like omp-v1.2.3 or unpoller-v5.5.1-r1, got ${tag}`);
	return { packageName: match[1] as PackageName, version: match[2] };
}

export interface PinnedAsset {
	/** GitHub release asset id: the only handle a private asset can be downloaded by. */
	id: number;
	/** SRI hash (`sha256-<base64>`) for fetchurl. */
	hash: string;
}

export interface ReleasePin {
	/** GitHub `owner/repo` the release lives in. */
	repo: string;
	/** Fork release tag, including any -rN rebuild suffix. */
	tag: string;
	version: string;
	/** asset name → id + hash, ordered as in SHA256SUMS.txt. */
	assets: Record<string, PinnedAsset>;
}

/**
 * @param assetIds name → id of every asset uploaded to the release.
 *   SHA256SUMS.txt lists the files it hashes; each needs an uploaded asset.
 */
export function parseReleasePin(
	repo: string,
	tag: string,
	checksums: string,
	assetIds: Record<string, number>,
): ReleasePin {
	const { packageName, version } = parseReleaseTag(tag);
	const assets: Record<string, PinnedAsset> = {};
	for (const line of checksums.split("\n")) {
		if (line.trim() === "") continue;
		const match = /^([0-9a-f]{64})  (\S+)$/.exec(line);
		if (!match) throw new Error(`malformed SHA256SUMS.txt line: ${JSON.stringify(line)}`);
		const name = match[2];
		if (Object.hasOwn(assets, name)) throw new Error(`release ${tag} lists ${name} twice in SHA256SUMS.txt`);
		const id = Object.hasOwn(assetIds, name) ? assetIds[name] : undefined;
		if (id === undefined) throw new Error(`release ${tag} lists ${name} in SHA256SUMS.txt but has no such asset`);
		assets[name] = { id, hash: `sha256-${Buffer.from(match[1], "hex").toString("base64")}` };
	}
	PACKAGE_RULES[packageName](tag, Object.keys(assets));
	return { repo, tag, version, assets };
}

export function renderReleasePin(pin: ReleasePin): string {
	return `${JSON.stringify(pin, null, "\t")}\n`;
}

/** Derived from the matched package name only, never from user-supplied path text. */
function pinFileFor(packageName: PackageName): string {
	return path.join(import.meta.dir, "..", "nix", packageName, "release.json");
}

function githubToken(): string {
	const fromEnv = process.env.GITHUB_TOKEN ?? process.env.GH_TOKEN;
	if (fromEnv) return fromEnv;
	const gh = Bun.spawnSync(["gh", "auth", "token"]);
	const fromGh = gh.success ? gh.stdout.toString().trim() : "";
	if (!fromGh) throw new Error("set GITHUB_TOKEN (or GH_TOKEN), or log in with `gh auth login`");
	return fromGh;
}

let token: string | undefined;

async function api(pathname: string, accept: string): Promise<Response> {
	token ??= githubToken();
	const url = `https://api.github.com${pathname}`;
	const res = await fetch(url, {
		headers: { accept, authorization: `Bearer ${token}`, "x-github-api-version": "2022-11-28" },
	});
	if (!res.ok) throw new Error(`GET ${url} failed: ${res.status} ${res.statusText}`);
	return res;
}

interface ReleaseResponse {
	tag_name: string;
	assets: { id: number; name: string }[];
}

async function fetchRelease(ref: string): Promise<ReleaseResponse> {
	const res = await api(`/repos/${REPO}/releases/${ref}`, "application/vnd.github+json");
	return (await res.json()) as ReleaseResponse;
}

async function fetchTaggedRelease(tag: string): Promise<ReleaseResponse> {
	const release = await fetchRelease(`tags/${tag}`);
	if (release.tag_name !== tag) throw new Error(`asked for release ${tag}, the API returned ${release.tag_name}`);
	return release;
}

async function fetchAsset(id: number): Promise<string> {
	const res = await api(`/repos/${REPO}/releases/assets/${id}`, "application/octet-stream");
	return res.text();
}

async function pinRelease(release: ReleaseResponse): Promise<void> {
	const { packageName } = parseReleaseTag(release.tag_name);
	const assetIds = Object.fromEntries(release.assets.map(asset => [asset.name, asset.id]));
	const sumsId = assetIds["SHA256SUMS.txt"];
	if (sumsId === undefined) throw new Error(`release ${release.tag_name} has no SHA256SUMS.txt`);
	const pin = parseReleasePin(REPO, release.tag_name, await fetchAsset(sumsId), assetIds);
	const pinFile = pinFileFor(packageName);
	await Bun.write(pinFile, renderReleasePin(pin));
	console.log(`pinned ${REPO} ${release.tag_name} in ${path.relative(process.cwd(), pinFile)}`);
}

async function main(): Promise<void> {
	const tagArg = process.argv[2];
	if (tagArg === undefined) {
		const release = await fetchRelease("latest");
		// Every other package's release is created with --latest=false; `latest` must stay OMP.
		if (parseReleaseTag(release.tag_name).packageName !== "omp") {
			throw new Error(`latest release ${release.tag_name} is not an OMP release; pass the tag explicitly`);
		}
		await pinRelease(release);
		return;
	}
	// Validate an explicit tag before it reaches a URL.
	parseReleaseTag(tagArg);
	await pinRelease(await fetchTaggedRelease(tagArg));
}

if (import.meta.main) {
	await main();
}
