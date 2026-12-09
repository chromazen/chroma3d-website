// Offline application-data restore drill. Never connects to the hosted database.
import { spawn } from 'node:child_process';
import { readFile, readdir, writeFile, appendFile, mkdir, rm, stat } from 'node:fs/promises';
import { createServer, connect } from 'node:net';
import { randomBytes, createHash } from 'node:crypto';
import { resolve, join, isAbsolute, relative, sep } from 'node:path';
import { unseal, safePath } from './backup.mjs';

const [backupArg, targetArg, resultArg] = process.argv.slice(2);
const applyForward = process.argv[5] === '--apply-forward-migrations';
const binary = process.env.CHROMA_RESTORE_PG_BIN;
const pass = process.env.CHROMA_BACKUP_PASSPHRASE;
if (!backupArg || !targetArg || !resultArg || !isAbsolute(binary || '') || !pass || pass.length < 20)
  throw Error('Supply encrypted backup, new private workspace, result path, absolute PostgreSQL bin directory and private backup passphrase.');
const backup = resolve(backupArg), target = resolve(targetArg), resultPath = resolve(resultArg);
const repo = resolve(import.meta.dirname, '..');
const within = (parent, child) => { const p = relative(parent, child); return !p || !p.startsWith('..' + sep) && p !== '..' && !isAbsolute(p); };
if (within(repo, target) || within(backup, target) || within(target, backup) || within(target, resultPath))
  throw Error('Use a new private workspace outside the repository/backup; keep the result outside the disposable workspace.');
try { await stat(target); throw Error('Restore workspace already exists; refusing to overwrite.'); }
catch (e) { if (e.code !== 'ENOENT') throw e; }
const nonce = randomBytes(24).toString('hex'), password = randomBytes(32).toString('hex');
await mkdir(target, { mode: 0o700 });
await writeFile(join(target, '.chroma-restore-owned'), nonce, { mode: 0o600 });
const data = join(target, 'database'), dump = join(target, 'database.dump');
const executable = name => join(binary, name + (process.platform === 'win32' ? '.exe' : ''));
const localEnv = { ...process.env, PGHOST: '127.0.0.1', PGHOSTADDR: '127.0.0.1', PGUSER: 'chroma_restore', PGDATABASE: 'postgres',
  PGPASSWORD: password, PGSSLMODE: 'disable', PGCONNECT_TIMEOUT: '3', PGOPTIONS: '-c timezone=UTC' };
// Never allow inherited service/connection settings to redirect libpq.
for (const key of ['PGSERVICE', 'PGSERVICEFILE', 'PGPASSFILE', 'PGREQUIRESSL']) delete localEnv[key];
let stage = 'decrypt', started = false, port;
async function run(exe, args, input = '', env = localEnv) {
  return await new Promise((ok, fail) => {
    const child = spawn(exe, args, { env, windowsHide: true, stdio: ['pipe', 'pipe', 'pipe'] });
    let out = '', err = '';
    child.stdout.on('data', b => out += b); child.stderr.on('data', b => err += b);
    child.on('error', () => fail(Error(stage + ': could not start local tool')));
    let finished = false;
    const finish = code => {
      if (finished) return; finished = true;
      if (!code) return ok(out);
      const first = err.split(/\r?\n/).find(l => /ERROR:|FATAL:|error:/i.test(l)) || 'local command failed';
      const safe = first.replaceAll(password, '[private]').replaceAll(pass, '[private]')
        .replace(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi, '[private email]').replace(/[a-f0-9]{40,}/gi, '[private verifier]').slice(0, 220);
      fail(Error(stage + ': ' + safe));
    };
    child.on('close', finish);
    child.on('exit', code => {
      // Windows pg_ctl starts a background server that can retain inherited pipe
      // handles. Its process exit is authoritative; waiting for pipe close hangs.
      if (/pg_ctl(?:\.exe)?$/i.test(exe)) { child.stdout.destroy(); child.stderr.destroy(); finish(code); }
    });
    child.stdin.end(input);
  });
}
const psql = sql => run(executable('psql'), ['-X', '-q', '-v', 'ON_ERROR_STOP=1', '-At'], sql);
const result = { project: 'mbilemzzpoxdwujyswfk', kind: 'isolated_native_application_restore', started_at: new Date().toISOString(),
  external_io_disabled: true, application_database_restored: false, hosted_supabase_platform_equivalence: false,
  limitations: ['Auth, Storage HTTP, SMTP, Cron, Realtime and Vault runtime are not recreated. Platform HTTP/Cron/Vault entrypoints are inert. Encrypted source backup remains intact.'] };
try {
  await unseal(join(backup, 'manifest.enc'), join(target, 'manifest.json'), pass);
  const manifest = JSON.parse(await readFile(join(target, 'manifest.json'), 'utf8'));
  if (manifest.project !== result.project || manifest.version !== 1) throw Error('Backup identity/version mismatch');
  result.backup_created_at = manifest.created;
  await unseal(join(backup, 'database.enc'), dump, pass, manifest.database);
  for (const o of manifest.objects) {
    if (!/^[a-f0-9]{64}\.enc$/.test(o.archive)) throw Error('Invalid encrypted Storage archive name');
    await unseal(join(backup, o.archive), safePath(target, 'storage/' + o.bucket + '/' + o.name), pass, o);
  }
  result.storage_objects_verified = manifest.objects.length;
  result.storage_bytes_verified = manifest.objects.reduce((n, o) => n + o.size, 0);
  stage = 'initialize';
  const passwordPath = join(target, 'temporary-password.txt');
  await writeFile(passwordPath, password, { mode: 0o600 });
  result.postgresql_version = (await run(executable('postgres'), ['--version'])).trim();
  await run(executable('initdb'), ['-D', data, '-U', 'chroma_restore', '--encoding=UTF8', '--locale=C', '--auth=scram-sha-256', '--pwfile=' + passwordPath]);
  const reserve = createServer();
  await new Promise((ok, fail) => { reserve.once('error', fail); reserve.listen(0, '127.0.0.1', ok); });
  port = reserve.address().port; await new Promise(ok => reserve.close(ok));
  if (port < 1025 || [5432, 54322].includes(port)) throw Error('Unexpected local test port');
  localEnv.PGPORT = String(port);
  await appendFile(join(data, 'postgresql.conf'), `\nlisten_addresses='127.0.0.1'\nport=${port}\nunix_socket_directories=''\nmax_connections=8\nshared_buffers='32MB'\n`);
  started = true; // On startup uncertainty, retain the workspace unless shutdown is proven.
  await run(executable('pg_ctl'), ['-D', data, '-l', join(target, 'postgres.log'), '-w', 'start']);
  started = true;
  if ((await psql(`select host(inet_server_addr())='127.0.0.1' and inet_server_port()=${port};`)).trim() !== 't') throw Error('Local server binding mismatch');
  stage = 'platform compatibility bootstrap';
  await psql(`create role anon; create role authenticated; create role service_role bypassrls;
    create role supabase_auth_admin; create role supabase_storage_admin; create role authenticator;
    create schema extensions; create extension pgcrypto with schema extensions;
    create schema net; create schema vault; create schema cron;
    create table net._http_response(id bigint,status_code int,content_type text,headers jsonb,content text,timed_out boolean,error_msg text,created timestamptz);
    create function net.http_post(url text,body jsonb default '{}',params jsonb default '{}',headers jsonb default '{}',timeout_milliseconds integer default 5000) returns bigint language plpgsql as $$begin raise exception 'RESTORE_DRILL_NO_EXTERNAL_IO';end$$;
    create table vault.secrets(id uuid primary key,secret text,name text,description text,created_at timestamptz,updated_at timestamptz);
    create view vault.decrypted_secrets as select id,null::text as decrypted_secret,name,description,created_at,updated_at from vault.secrets;
    create function vault.create_secret(text,text default null,text default '') returns uuid language plpgsql as $$begin raise exception 'RESTORE_DRILL_NO_EXTERNAL_IO';end$$;
    create function vault.update_secret(uuid,text default null,text default null,text default null) returns void language plpgsql as $$begin raise exception 'RESTORE_DRILL_NO_EXTERNAL_IO';end$$;
    create function cron.schedule(text,text,text) returns bigint language plpgsql as $$begin raise exception 'RESTORE_DRILL_NO_EXTERNAL_IO';end$$;`);
  stage = 'restore schema';
  const toc = await run(executable('pg_restore'), ['--list', dump]);
  const allowed = toc.split(/\r?\n/).filter(l => !l.startsWith(';') && / (public|private|auth|storage|supabase_migrations) /.test(l)
    && !/ (ACL|COMMENT|EXTENSION|PUBLICATION|SUBSCRIPTION|EVENT TRIGGER) /.test(l) && !/ SCHEMA - public /.test(l));
  if (!allowed.length) throw Error('No application schema entries found');
  const list = join(target, 'application.list'); await writeFile(list, allowed.join('\n') + '\n');
  const common = ['--no-owner', '--no-acl', '--exit-on-error', '--use-list=' + list];
  for (const section of ['pre-data', 'data', 'post-data']) {
    stage = 'restore ' + section;
    await run(executable('pg_restore'), [...common, '--section=' + section, '--dbname=postgres', dump]);
  }
  stage = 'compare restored data';
  const dataSql = await run(executable('pg_restore'), [...common, '--section=data', '--file=-', dump]);
  const lines = dataSql.split(/\r?\n/); const expected = [];
  for (let i = 0; i < lines.length; i++) {
    const m = /^COPY ((?:"[^"]+"|[a-z_]+)\.(?:"[^"]+"|[a-z_]+)) \(/.exec(lines[i]);
    if (!m) continue;
    let count = 0; while (++i < lines.length && lines[i] !== '\\.') count++;
    if (i === lines.length) throw Error('Malformed backup COPY stream');
    expected.push([m[1], count]);
  }
  if (!expected.length) throw Error('No backup table data found');
  const actual = (await psql(expected.map(([table]) => `select count(*) from ${table};`).join('\n'))).trim().split(/\r?\n/).map(Number);
  if (actual.length !== expected.length || expected.some(([, n], i) => actual[i] !== n)) throw Error('Restored row counts differ from backup COPY data');
  result.tables_verified = expected.length;
  result.rows_verified = expected.reduce((sum, [, n]) => sum + n, 0);
  result.restored_migration_count = Number((await psql('select count(*) from supabase_migrations.schema_migrations;')).trim());
  result.public_rls_enabled = (await psql("select bool_and(relrowsecurity) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r';")).trim() === 't';
  if (!result.public_rls_enabled) throw Error('Restored public table RLS mismatch');
  if (applyForward) {
    stage = 'apply local forward migrations';
    const latest = (await psql('select max(version) from supabase_migrations.schema_migrations;')).trim();
    const dir = join(repo, 'supabase', 'migrations');
    const pending = (await readdir(dir)).filter(f => /^\d{14}_.+\.sql$/.test(f) && f.slice(0,14) > latest).sort();
    for (const file of pending) {
      const sql = await readFile(join(dir, file), 'utf8');
      await psql(`begin;\n${sql}\ninsert into supabase_migrations.schema_migrations(version,name,statements) values('${file.slice(0,14)}','${file.slice(15,-4)}',array['${sql.replaceAll("'", "''")}']);\ncommit;`);
    }
    result.forward_migrations_applied = pending;
    result.resulting_migration_count = Number((await psql('select count(*) from supabase_migrations.schema_migrations;')).trim());
    result.forward_preserves_closed_gates = (await psql(`select not live_enabled and email_test_mode and
      not (select tax_approved or invoice_approved from private.business_profile) and not (select approved from private.cost_parameters)
      from private.commerce_settings;`)).trim() === 't';
    if (!result.forward_preserves_closed_gates) throw Error('Restored forward migration changed an approval gate');
  }
  result.application_database_restored = true;
  result.archive_sha256 = createHash('sha256').update(await readFile(dump)).digest('hex');
} catch (error) {
  result.failure = error.message; process.exitCode = 1;
} finally {
  if (started) {
    stage = 'shutdown';
    try { await run(executable('pg_ctl'), ['-D', data, '-m', 'fast', '-w', 'stop']); result.shutdown_clean = true; }
    catch { result.shutdown_clean = false; process.exitCode = 1; }
  }
  if (port && result.shutdown_clean) {
    result.port_closed = await new Promise(ok => { const s = connect({ host: '127.0.0.1', port }); s.once('error', () => ok(true)); s.once('connect', () => { s.end(); ok(false); }); });
  }
  if ((!started || result.shutdown_clean && result.port_closed) && (await readFile(join(target, '.chroma-restore-owned'), 'utf8')) === nonce) {
    // Only this newly created, marked directory is removable. Never the source backup.
    if (!within(repo, target) && !within(target, backup) && !within(backup, target)) {
      await rm(target, { recursive: true, force: false }); result.disposable_plaintext_removed = true;
    }
  }
  result.completed_at = new Date().toISOString();
  await writeFile(resultPath, JSON.stringify(result, null, 2) + '\n');
  console.log(JSON.stringify(result));
}
