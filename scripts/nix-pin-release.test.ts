import { describe, expect, it } from "bun:test";
import { parseReleasePin, parseReleaseTag, renderReleasePin } from "./nix-pin-release";

// SHA256SUMS.txt as written by scripts/ci-release-checksums.ts: `<hex>  <name>`,
// sorted by name. The fork's build-binary.yml ships exactly this set (linux-x64
// only). The omp-linux-x64 digest is the real v18.4.8 one.
const SUMS = [
	"0000000000000000000000000000000000000000000000000000000000000001  LICENSE",
	"0000000000000000000000000000000000000000000000000000000000000002  THIRD-PARTY-NOTICES.txt",
	"1b88f7a0da3f61edda915d836e11f63f20f2b56aeac2ddfa4ece0faa726f31c2  omp-linux-x64",
];
// Uploaded assets as the releases API reports them; SHA256SUMS.txt itself is
// uploaded too but is never pinned.
const IDS = { LICENSE: 11, "THIRD-PARTY-NOTICES.txt": 12, "omp-linux-x64": 13, "SHA256SUMS.txt": 14 };

describe("parseReleasePin", () => {
	// Nix's fetchurl only accepts the SRI form; a hex digest or a wrong base64
	// encoding makes every `nix build .#omp-bin` fail with a hash mismatch.
	// The asset id is the only thing a private asset can be downloaded by.
	it("pins repo, version and per-asset id + SRI hash", () => {
		const pin = parseReleasePin("1Jo1/omp", "omp-v18.4.8", `${SUMS.join("\n")}\n`, IDS);
		expect(pin.repo).toBe("1Jo1/omp");
		expect(pin.version).toBe("18.4.8");
		expect(pin.assets["omp-linux-x64"]).toEqual({
			id: 13,
			hash: "sha256-G4j3oNo/Ye3akV2DbhH2PyDytWrqwt36Ts4PqnJvMcI=",
		});
		expect(Object.keys(pin.assets)).toEqual(["LICENSE", "THIRD-PARTY-NOTICES.txt", "omp-linux-x64"]);
		expect(renderReleasePin(pin).endsWith("}\n")).toBe(true);
	});

	it("rejects a checksum entry whose asset was never uploaded", () => {
		const { "omp-linux-x64": _, ...withoutBinaryUpload } = IDS;
		expect(() => parseReleasePin("1Jo1/omp", "omp-v18.4.8", SUMS.join("\n"), withoutBinaryUpload)).toThrow(
			/omp-linux-x64.*no such asset/,
		);
	});

	it("rejects a release that lacks a doc asset package-bin.nix installs everywhere", () => {
		const withoutNotices = SUMS.filter(line => !line.endsWith("THIRD-PARTY-NOTICES.txt")).join("\n");
		expect(() => parseReleasePin("1Jo1/omp", "omp-v18.4.8", withoutNotices, IDS)).toThrow(/THIRD-PARTY-NOTICES\.txt/);
	});

	it("rejects a release with docs but no binary", () => {
		const docsOnly = SUMS.filter(line => !line.endsWith("omp-linux-x64")).join("\n");
		expect(() => parseReleasePin("1Jo1/omp", "omp-v18.4.8", docsOnly, IDS)).toThrow(/no omp-\* binary/);
	});
});

// The set build-workmux.yml publishes for workmux: no OMP notices, one binary.
const WORKMUX_SUMS = [
	"0000000000000000000000000000000000000000000000000000000000000003  LICENSE",
	"d2a8ef3c5f1e7b6a49c0a1f3e2d4b5c6a7f8e9d0c1b2a3f4e5d6c7b8a9f0e1d2  workmux-linux-x64",
];
const WORKMUX_IDS = { LICENSE: 21, "workmux-linux-x64": 22, "SHA256SUMS.txt": 23 };

describe("parseReleasePin for workmux", () => {
	it("pins a workmux-v release with the prefix stripped from the version", () => {
		const pin = parseReleasePin("1Jo1/omp", "workmux-v0.1.288", `${WORKMUX_SUMS.join("\n")}\n`, WORKMUX_IDS);
		expect(pin).toEqual({
			repo: "1Jo1/omp",
			tag: "workmux-v0.1.288",
			version: "0.1.288",
			assets: {
				LICENSE: { id: 21, hash: "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAM=" },
				"workmux-linux-x64": { id: 22, hash: "sha256-0qjvPF8ee2pJwKHz4tS1xqf46dDBsqP05dbHuKnw4dI=" },
			},
		});
	});

	it("rejects a release without its license", () => {
		expect(() => parseReleasePin("1Jo1/omp", "workmux-v0.1.288", WORKMUX_SUMS[1], WORKMUX_IDS)).toThrow(
			/missing assets: LICENSE/,
		);
	});

	it("rejects a release without its binary", () => {
		expect(() => parseReleasePin("1Jo1/omp", "workmux-v0.1.288", WORKMUX_SUMS[0], WORKMUX_IDS)).toThrow(
			/missing assets: workmux-linux-x64/,
		);
	});

	it("rejects a binary listed in the checksums but never uploaded", () => {
		const { "workmux-linux-x64": _, ...withoutBinaryUpload } = WORKMUX_IDS;
		expect(() =>
			parseReleasePin("1Jo1/omp", "workmux-v0.1.288", WORKMUX_SUMS.join("\n"), withoutBinaryUpload),
		).toThrow(/workmux-linux-x64.*no such asset/);
	});

	it("rejects a checksum file naming an asset twice instead of taking the last hash", () => {
		const duplicated = [...WORKMUX_SUMS, `${"f".repeat(64)}  workmux-linux-x64`].join("\n");
		expect(() => parseReleasePin("1Jo1/omp", "workmux-v0.1.288", duplicated, WORKMUX_IDS)).toThrow(
			/workmux-linux-x64 twice/,
		);
	});

	it("rejects a foreign binary in a workmux release", () => {
		const withOmp = [...WORKMUX_SUMS, SUMS[2]].join("\n");
		expect(() =>
			parseReleasePin("1Jo1/omp", "workmux-v0.1.288", withOmp, { ...WORKMUX_IDS, "omp-linux-x64": 13 }),
		).toThrow(/unexpected assets: omp-linux-x64/);
	});

	it("does not pin workmux files under an OMP tag", () => {
		expect(() => parseReleasePin("1Jo1/omp", "omp-v0.1.288", WORKMUX_SUMS.join("\n"), WORKMUX_IDS)).toThrow(
			/missing assets: THIRD-PARTY-NOTICES\.txt/,
		);
	});
});

describe.each([
	["unpoller-linux-x64", "unpoller-v5.5.1", "5.5.1"],
])("parseReleasePin for %s", (binary, tag, version) => {
	const sums = [`${"0".repeat(63)}4  LICENSE`, `${"0".repeat(63)}5  ${binary}`];
	const ids = { LICENSE: 41, [binary]: 42, "SHA256SUMS.txt": 43 };

	it("pins the license and the binary", () => {
		const pin = parseReleasePin("1Jo1/nix-builder", tag, sums.join("\n"), ids);
		expect(pin.version).toBe(version);
		expect(Object.keys(pin.assets)).toEqual(["LICENSE", binary]);
	});

	it("keeps the rebuild suffix in the tag and out of the version", () => {
		const pin = parseReleasePin("1Jo1/nix-builder", `${tag}-r2`, sums.join("\n"), ids);
		expect(pin.tag).toBe(`${tag}-r2`);
		expect(pin.version).toBe(version);
	});

	it("rejects a release without its binary", () => {
		expect(() => parseReleasePin("1Jo1/nix-builder", tag, sums[0], ids)).toThrow(`missing assets: ${binary}`);
	});
});

describe("parseReleaseTag", () => {
	it("maps the tag prefix to the package", () => {
		expect(parseReleaseTag("omp-v19.4.0")).toEqual({ packageName: "omp", version: "19.4.0" });
		expect(parseReleaseTag("workmux-v0.1.288")).toEqual({ packageName: "workmux", version: "0.1.288" });
		expect(parseReleaseTag("unpoller-v5.5.1")).toEqual({ packageName: "unpoller", version: "5.5.1" });
		expect(parseReleaseTag("unpoller-v5.5.1-r2")).toEqual({ packageName: "unpoller", version: "5.5.1" });
	});

	it.each([
		"0.1.288",
		"workmux-0.1.288",
		"workmux-v0.1",
		"v19.4.0",
		"omp-19.4.0",
		"omp-v19.4.0-rc.1",
		"v19.4.0-rc.1",
		"workmux-v0.1.288-beta",
		"../omp-v1.2.3",
		"other-package-v0.4.84",
		"unpoller-v5.5",
		"unpoller-v5.5.1-r0",
		"unpoller-v5.5.1-r",
		"unpoller-v5.5.1-r01",
	])(
		"rejects %p",
		tag => {
			expect(() => parseReleaseTag(tag)).toThrow(/stable release tag/);
		},
	);
});
