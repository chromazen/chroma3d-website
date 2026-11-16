import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, readFile, writeFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Readable } from "node:stream";
import { seal, unseal, safePath } from "../../scripts/backup.mjs";
test("encrypted Storage-file restore preserves bytes and detects tampering", async () => {
  const root = await mkdtemp(join(tmpdir(), "chroma-backup-qa-"));
  const pass = "QA-only passphrase used for encrypted roundtrip";
  try {
    const body = Buffer.from("solid QA STL\nendsolid");
    const encrypted = join(root, "object.enc");
    const expected = await seal(Readable.from([body]), encrypted, pass);
    assert(!(await readFile(encrypted)).includes(body));
    await unseal(encrypted, join(root, "restored.stl"), pass, expected);
    assert.deepEqual(await readFile(join(root, "restored.stl")), body);
    const bytes = await readFile(encrypted);
    bytes[40] ^= 1;
    await writeFile(join(root, "bad.enc"), bytes);
    await assert.rejects(
      unseal(join(root, "bad.enc"), join(root, "bad.stl"), pass, expected),
    );
    assert.throws(() => safePath(root, "../../outside"), /Unsafe/);
    assert.throws(() => safePath(root, "C:\\outside"), /Unsafe/);
  } finally {
    await rm(root, { recursive: true, force: true });
  }
});
