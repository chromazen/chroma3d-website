import {
  createCipheriv,
  createDecipheriv,
  randomBytes,
  scryptSync,
  createHash,
} from "node:crypto";
import { createReadStream, createWriteStream } from "node:fs";
import { mkdir, readFile, writeFile, stat } from "node:fs/promises";
import { resolve, join, relative, isAbsolute } from "node:path";
import { Readable, Transform } from "node:stream";
import { pipeline } from "node:stream/promises";
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";

const magic = Buffer.from("C3BACK01");
export function safePath(root, name) {
  if (!name || name.includes("\\") || name.includes("\0") || isAbsolute(name))
    throw Error("Unsafe restore path");
  const target = resolve(root, name),
    rel = relative(resolve(root), target);
  if (
    rel === ".." ||
    rel.startsWith("../") ||
    rel.startsWith("..\\") ||
    isAbsolute(rel)
  )
    throw Error("Unsafe restore path");
  return target;
}
function password() {
  const value = process.env.CHROMA_BACKUP_PASSPHRASE;
  if (!value || value.length < 20)
    throw Error(
      "Set CHROMA_BACKUP_PASSPHRASE privately (at least 20 characters).",
    );
  return value;
}
export async function seal(source, path, pass) {
  const salt = randomBytes(16),
    iv = randomBytes(12),
    cipher = createCipheriv("aes-256-gcm", scryptSync(pass, salt, 32), iv);
  const hash = createHash("sha256");
  let size = 0;
  const audit = new Transform({
    transform(chunk, _, cb) {
      hash.update(chunk);
      size += chunk.length;
      cb(null, chunk);
    },
  });
  const header = Buffer.concat([magic, salt, iv]);
  cipher.setAAD(header);
  const output = createWriteStream(path, { flags: "wx", mode: 0o600 });
  output.write(header);
  await pipeline(source, audit, cipher, output, { end: false });
  await new Promise((ok, fail) => {
    output.on("error", fail);
    output.end(cipher.getAuthTag(), ok);
  });
  return { sha256: hash.digest("hex"), size };
}
export async function unseal(path, destination, pass, expected) {
  const size = (await stat(path)).size;
  if (size < 52) throw Error("Incomplete encrypted backup");
  const { open } = await import("node:fs/promises"),
    file = await open(path, "r");
  const header = Buffer.alloc(36),
    tag = Buffer.alloc(16);
  try {
    await file.read(header, 0, 36, 0);
    await file.read(tag, 0, 16, size - 16);
  } finally {
    await file.close();
  }
  if (!header.subarray(0, 8).equals(magic))
    throw Error("Invalid backup format");
  const decipher = createDecipheriv(
    "aes-256-gcm",
    scryptSync(pass, header.subarray(8, 24), 32),
    header.subarray(24),
  );
  decipher.setAAD(header);
  decipher.setAuthTag(tag);
  const hash = createHash("sha256");
  let length = 0;
  const verify = new Transform({
    transform(chunk, _, cb) {
      hash.update(chunk);
      length += chunk.length;
      cb(null, chunk);
    },
  });
  await mkdir(resolve(destination, ".."), { recursive: true });
  await pipeline(
    createReadStream(path, { start: 36, end: size - 17 }),
    decipher,
    verify,
    createWriteStream(destination, { flags: "wx", mode: 0o600 }),
  );
  const digest = hash.digest("hex");
  if (expected && (expected.sha256 !== digest || expected.size !== length))
    throw Error("Backup hash/size mismatch");
  return { sha256: digest, size: length };
}
async function api(path, body) {
  const key = process.env.CHROMA_BACKUP_SERVICE_KEY;
  if (!key)
    throw Error(
      "Set the Chroma3D service key privately in CHROMA_BACKUP_SERVICE_KEY.",
    );
  const response = await fetch(
    "https://mbilemzzpoxdwujyswfk.supabase.co/storage/v1/" + path,
    {
      method: body ? "POST" : "GET",
      headers: {
        Authorization: "Bearer " + key,
        apikey: key,
        "Content-Type": "application/json",
      },
      body: body ? JSON.stringify(body) : undefined,
    },
  );
  if (!response.ok)
    throw Error("Storage backup request failed: HTTP " + response.status);
  return response;
}
async function exportBackup(directory) {
  const dir = resolve(directory),
    rel = relative(process.cwd(), dir);
  if (!rel || (!rel.startsWith("..") && !isAbsolute(rel)))
    throw Error("Choose a private backup directory outside the repository.");
  // A new directory is mandatory: never overwrite an older backup.
  await mkdir(dir, { mode: 0o700 });
  const pass = password(),
    url = new URL(process.env.CHROMA_BACKUP_DATABASE_URL || "");
  if (
    ![url.hostname, url.username, url.pathname].some((s) =>
      s.includes("mbilemzzpoxdwujyswfk"),
    )
  )
    throw Error("Database connection must identify the Chroma3D project.");
  const env = {
    ...process.env,
    PGHOST: url.hostname,
    PGPORT: url.port || "5432",
    PGUSER: decodeURIComponent(url.username),
    PGPASSWORD: decodeURIComponent(url.password),
    PGDATABASE: url.pathname.slice(1),
    PGSSLMODE: "require",
  };
  // Credentials stay in the child environment, never in command arguments or output.
  const dumpBinary = process.env.CHROMA_BACKUP_PG_DUMP || "pg_dump";
  if (process.env.CHROMA_BACKUP_PG_DUMP && !isAbsolute(dumpBinary))
    throw Error("CHROMA_BACKUP_PG_DUMP must be an absolute executable path.");
  const child = spawn(dumpBinary, ["-Fc", "--no-owner", "--no-acl"], {
    env,
    windowsHide: true,
    stdio: ["ignore", "pipe", "pipe"],
  });
  child.stderr.resume();
  const completion = new Promise((ok, fail) => {
    child.once("error", () =>
      fail(Error("pg_dump is required; install matching PostgreSQL tools.")),
    );
    child.once("close", (code) =>
      code === 0
        ? ok()
        : fail(
            Error("Database export failed; no complete backup was recorded."),
          ),
    );
  });
  const database = await Promise.all([
    seal(child.stdout, join(dir, "database.enc"), pass),
    completion,
  ]).then(([info]) => info);
  const manifest = {
    version: 1,
    project: "mbilemzzpoxdwujyswfk",
    created: new Date().toISOString(),
    database,
    objects: [],
    buckets: await (await api("bucket")).json(),
  };
  for (const bucket of manifest.buckets) {
    const prefixes = [""];
    while (prefixes.length) {
      const prefix = prefixes.shift();
      let offset = 0;
      while (true) {
        const rows = await (
          await api("object/list/" + encodeURIComponent(bucket.id), {
            prefix,
            limit: 100,
            offset,
            sortBy: { column: "name", order: "asc" },
          })
        ).json();
        for (const row of rows) {
          const name = prefix ? prefix + "/" + row.name : row.name;
          if (!row.id) {
            prefixes.push(name);
            continue;
          }
          const archive =
            createHash("sha256")
              .update(bucket.id + "/" + name)
              .digest("hex") + ".enc";
          const response = await api(
            "object/" +
              encodeURIComponent(bucket.id) +
              "/" +
              name.split("/").map(encodeURIComponent).join("/"),
          );
          const info = await seal(
            Readable.fromWeb(response.body),
            join(dir, archive),
            pass,
          );
          manifest.objects.push({ bucket: bucket.id, name, archive, ...info });
        }
        if (rows.length < 100) break;
        offset += rows.length;
      }
    }
  }
  await seal(
    Readable.from([JSON.stringify(manifest)]),
    join(dir, "manifest.enc"),
    pass,
  );
  await writeFile(
    join(dir, "COMPLETE.txt"),
    "Chroma3D encrypted export complete. Verify an isolated restore before relying on it.\n",
    { flag: "wx", mode: 0o600 },
  );
  console.log(
    "Encrypted database and Storage export complete. Object count: " +
      manifest.objects.length,
  );
}
async function restoreFiles(source, destination) {
  const pass = password(),
    target = resolve(destination);
  await mkdir(target, { mode: 0o700 });
  const manifestPath = join(target, "manifest.json");
  await unseal(join(source, "manifest.enc"), manifestPath, pass);
  const manifest = JSON.parse(await readFile(manifestPath, "utf8"));
  if (manifest.project !== "mbilemzzpoxdwujyswfk" || manifest.version !== 1)
    throw Error("Backup project/version mismatch");
  await unseal(
    join(source, "database.enc"),
    join(target, "database.dump"),
    pass,
    manifest.database,
  );
  for (const object of manifest.objects) {
    if (!/^[a-f0-9]{64}\.enc$/.test(object.archive))
      throw Error("Invalid archive entry");
    await unseal(
      join(source, object.archive),
      safePath(target, "storage/" + object.bucket + "/" + object.name),
      pass,
      object,
    );
  }
  console.log(
    "Files restored with authenticated encryption and SHA-256 verification. Database is NOT imported. Use an isolated empty PostgreSQL target.",
  );
}
if (
  process.argv[1] &&
  resolve(process.argv[1]) === fileURLToPath(import.meta.url)
) {
  try {
    const [command, source, destination] = process.argv.slice(2);
    if (command === "export" && source) await exportBackup(source);
    else if (command === "restore-files" && source && destination)
      await restoreFiles(source, destination);
    else
      throw Error(
        "Usage: node scripts/backup.mjs export PRIVATE_NEW_DIRECTORY | restore-files BACKUP NEW_PRIVATE_DIRECTORY",
      );
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
