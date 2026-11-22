import assert from 'node:assert/strict';
import { readFile, readdir } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';
import { resolve } from 'node:path';
import { createHash } from 'node:crypto';
// Isolated PostgreSQL/WASM. Platform queues, HTTP and SMTP are inert; no hosted calls.
export async function createLocalDatabase(beforeMigration = async () => {}) {
const modulePath = process.env.CHROMA_PGLITE_MODULE;
assert(modulePath, 'Set CHROMA_PGLITE_MODULE to an isolated PGlite installation');
const { PGlite } = await import(pathToFileURL(resolve(modulePath)).href);
const db = new PGlite();
await db.exec(`
create role anon; create role authenticated; create role service_role bypassrls;
create schema auth; create schema storage; create schema extensions; create schema vault; create schema cron; create schema net;
create table auth.users(id uuid primary key,email text,email_confirmed_at timestamptz);
insert into auth.users values ('10000000-0000-4000-8000-000000000001','owner@example.invalid',now()),
('10000000-0000-4000-8000-000000000002','chromazen.zen+customer2@gmail.com',now()),
('10000000-0000-4000-8000-000000000003','other@example.invalid',now());
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
create function auth.jwt() returns jsonb language sql stable as $$select coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb$$;
grant usage on schema auth to anon,authenticated,service_role;
grant execute on all functions in schema auth to anon,authenticated,service_role;
create table storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);
create publication supabase_realtime;
create function extensions.digest(text,text) returns bytea language sql immutable as $$select sha256(convert_to($1,'UTF8'))$$;
create function extensions.gen_random_bytes(integer) returns bytea language sql as $$select decode(repeat('ab',$1),'hex')$$;
create table vault.secrets(id uuid primary key default gen_random_uuid(),secret text,name text,description text);
create view vault.decrypted_secrets as select id,secret as decrypted_secret,name from vault.secrets;
create function vault.create_secret(secret text,name text,description text) returns uuid language sql as $$insert into vault.secrets(secret,name,description) values($1,$2,$3) returning id$$;
create function vault.update_secret(id uuid,secret text) returns void language sql as $$update vault.secrets set secret=$2 where secrets.id=$1$$;
create function cron.schedule(text,text,text) returns bigint language sql as $$select 1::bigint$$;
create table net._http_response(id bigint,status_code integer);
create function net.http_post(url text,body jsonb default '{}',params jsonb default '{}',headers jsonb default '{}',timeout_milliseconds integer default 5000) returns bigint language sql as $$select 1::bigint$$;
`);
 try {
  const files=(await readdir(new URL('../migrations/',import.meta.url))).filter(f=>f.endsWith('.sql')).sort();
  const hashes={};
  for(const file of files) {
   await beforeMigration(db,file);
   let sql=await readFile(new URL('../migrations/'+file,import.meta.url),'utf8');
   hashes[file]=createHash('sha256').update(sql).digest('hex');
   sql=sql.replace(/^create extension if not exists (pg_cron|pg_net)[^;]*;/gm,'');
   try { await db.exec(sql); } catch(error) { throw Error(`Migration ${file}: ${error.message}`); }
   if(file.endsWith('_business_schema.sql')) await db.exec(`insert into private.admin_members(user_id) values('10000000-0000-4000-8000-000000000001');`);
  }
  return {db,files,hashes};
 } catch(error) { await db.close();throw error; }
}
