"""Phase 5C: real PostgreSQL sessions; disposable loopback database only.

Requires the existing psycopg 3 installation. Pass an owner-private JSON connection
file, never credentials on the command line. Auth/Storage/Vault/Cron/HTTP are inert
platform doubles reused from local_database.mjs; no hosted or external operations.
Use a dedicated disposable cluster: bootstrap creates cluster-wide test roles.
"""
if not __debug__:
    raise RuntimeError("Run this verification without Python -O/-OO; safety assertions must remain enabled")

import argparse
import concurrent.futures
import hashlib
import json
import pathlib
import re
import secrets
import time
import uuid

import psycopg
from psycopg.types.json import Jsonb

ROOT = pathlib.Path(__file__).resolve().parents[2]
OWNER = "10000000-0000-4000-8000-000000000001"
EMAIL = "chromazen.zen+customer1@gmail.com"
MIGRATION = "20261121171935_guest_receipt_lifecycle.sql"
EXPECTED_HASH = "080dfde7ff9cdb06fd072614b73eb484b70cf07906de6cc93f5f04618a5daa10"


def validate_connection(value):
    required = {"host", "port", "dbname", "user", "password"}
    if not isinstance(value, dict) or not required.issubset(value) or set(value) - required - {"connect_timeout"}:
        raise ValueError("Use only the documented disposable connection fields")
    if value["host"] != "127.0.0.1" or value["dbname"] != "phase5c_receipts" or value["user"] != "phase5c_owner":
        raise ValueError("Only the dedicated loopback test database is permitted")
    if type(value["port"]) is not int or not 1024 < value["port"] < 65536 or value["port"] in (5432, 54322):
        raise ValueError("Use a nonstandard local test port")
    if not isinstance(value["password"], str) or len(value["password"]) < 16:
        raise ValueError("Use a strong temporary test password")
    # Explicit hostaddr also prevents PGHOSTADDR from redirecting libpq elsewhere.
    return {**value, "hostaddr": "127.0.0.1", "connect_timeout": 3, "sslmode": "disable"}


def digest(value):
    return hashlib.sha256(value.encode()).hexdigest()


def scalar(connection, query, args=()):
    return connection.execute(query, args).fetchone()[0]


def call(connection, name, **arguments):
    assert re.fullmatch(r"[a-z_]+", name)
    assert all(re.fullmatch(r"p_[a-z_]+", key) for key in arguments)
    query = "select public." + name + "(" + ",".join(key + "=>%s" for key in arguments) + ")"
    return scalar(connection, query, tuple(Jsonb(v) if isinstance(v, dict) else v for v in arguments.values()))


def bootstrap(connection):
    assert scalar(connection, "select current_database()") == "phase5c_receipts"
    assert scalar(connection, "select count(*) from pg_tables where schemaname='public'") == 0, "Use a fresh disposable database"
    source = (ROOT / "supabase/tests/local_database.mjs").read_text(encoding="utf-8")
    setup = re.search(r"await db\.exec\(`([\s\S]*?)`\);", source)
    assert setup, "Review platform doubles if their source format changes"
    # Roles are cluster-wide and may survive recreating this disposable database.
    for role in ["anon", "authenticated", "service_role"]:
        existing = connection.execute("select rolsuper,rolbypassrls from pg_roles where rolname=%s", (role,)).fetchone()
        if existing is None:
            connection.execute("create role " + role + (" bypassrls" if role == "service_role" else ""))
        else:
            assert existing == (False, role == "service_role"), "Unexpected existing test role privileges"
    connection.execute(setup.group(1).replace("create role anon; create role authenticated; create role service_role bypassrls;", ""))
    files = sorted((ROOT / "supabase/migrations").glob("*.sql"))
    assert len(files) == 28
    for file in files:
        sql = file.read_text(encoding="utf-8")
        if file.name == MIGRATION:
            assert hashlib.sha256(file.read_bytes()).hexdigest() == EXPECTED_HASH
        # These Supabase-only extensions are replaced by the existing inert doubles.
        sql = re.sub(r"^create extension if not exists (pg_cron|pg_net)[^;]*;", "", sql, flags=re.M)
        connection.execute(sql)
        if file.name.endswith("_business_schema.sql"):
            connection.execute("insert into private.admin_members(user_id) values(%s)", (OWNER,))
    return len(files)


class Verification:
    def __init__(self, config):
        self.connections = [psycopg.connect(**config, autocommit=True, application_name="chroma_phase5c_" + str(i)) for i in range(3)]
        self.observer, self.first, self.second = self.connections
        self.pids = [scalar(c, "select pg_backend_pid()") for c in self.connections]
        assert len(set(self.pids)) == 3, "Independent PostgreSQL backends required"
        for c in self.connections:
            c.execute("set statement_timeout='10s';set lock_timeout='5s'")
        self.pool = concurrent.futures.ThreadPoolExecutor(max_workers=1)
        self.results = []
        self.blocked_overlaps = 0

    def close(self):
        # Release holders before waiting for a failed/blocked worker to unwind.
        for c in self.connections:
            c.rollback()
        self.pool.shutdown(wait=True)
        for c in self.connections:
            c.close()

    def fixture(self):
        # Only synthetic rate windows in this disposable cluster; keep policy defaults.
        self.observer.execute("truncate private.rate_windows")
        request = uuid.uuid4()
        credential = secrets.token_hex(32)
        self.observer.execute("insert into public.requests(id,kind,name,email,title,specification,status) values(%s,'print','Phase 5C synthetic',%s,'Local concurrency fixture','{}','submitted')", (request, EMAIL))
        self.observer.execute("insert into private.receipts(id,secret_hash,payload_hash) values(%s,%s,%s)", (request, digest(credential), digest("local fixture")))
        call(self.observer, "guest_receipt_admin", p_id=request, p_actor=OWNER, p_action="verify_identity", p_reason="Independent synthetic ownership attestation for isolated concurrency tests", p_verified=True)
        return request, credential

    def issue(self, connection, request, challenge=None, proof=None):
        challenge = challenge or uuid.uuid4()
        proof = proof or secrets.token_hex(32)
        # Syntactically valid synthetic encrypted envelope, never decrypted or sent.
        accepted = call(connection, "guest_receipt_begin", p_challenge=challenge, p_reference=str(request), p_email=EMAIL, p_proof=proof,
                        p_sealed={"v": 1, "iv": "0" * 24, "data": "0" * 48}, p_network=digest(str(uuid.uuid4())), p_actor=None)
        return challenge, proof, accepted

    def verify(self, connection, challenge, proof, credential):
        return call(connection, "guest_receipt_verify", p_challenge=challenge, p_proof=proof, p_new_hash=digest(credential), p_network=digest(str(uuid.uuid4())))

    def matches(self, connection, request, credential):
        return call(connection, "receipt_matches", p_id=request, p_hash=digest(credential))

    def revoke(self, connection, request):
        return call(connection, "guest_receipt_admin", p_id=request, p_actor=OWNER, p_action="revoke", p_reason="Explicit synthetic administrative revocation for isolated concurrency tests", p_verified=False)

    def blocked(self, future):
        deadline = time.monotonic() + 4
        while time.monotonic() < deadline:
            blockers = scalar(self.observer, "select pg_blocking_pids(%s)", (self.pids[2],))
            if self.pids[1] in blockers:
                assert not future.done(), "Waiter must remain in flight while holder is uncommitted"
                self.blocked_overlaps += 1
                return
            if future.done():
                future.result()  # Surface a real SQL error without claiming concurrency.
                raise AssertionError("Expected actual overlapping transactions and a lock wait")
            time.sleep(0.02)
        raise AssertionError("PostgreSQL did not demonstrate the required lock overlap")

    def race(self, holder, waiter, rollback=False):
        self.first.execute("begin")
        held = holder()
        pending = self.pool.submit(waiter)
        try:
            self.blocked(pending)
        finally:
            self.first.rollback() if rollback else self.first.commit()
        return held, pending.result(timeout=12)

    def one_current(self, request, active, rejected, generation=2):
        assert self.matches(self.observer, request, active)
        assert all(not self.matches(self.observer, request, value) for value in rejected)
        row = self.observer.execute("select generation,expires_at-issued_at from private.receipts where id=%s", (request,)).fetchone()
        assert row[0] == generation and row[1].total_seconds() == 90 * 86400

    def record(self, name):
        self.results.append({"scenario": name, "outcome": "passed"})
        print("PASS " + name, flush=True)

    def run(self):
        # Two simultaneous renewal issuances: the later request replaces the pending challenge.
        request, old = self.fixture()
        a, b = self.race(lambda: self.issue(self.first, request), lambda: self.issue(self.second, request))
        assert a[2] and b[2]
        assert scalar(self.observer, "select count(*) from private.receipt_challenges where request_id=%s and consumed_at is null and invalidated_at is null", (request,)) == 1
        assert not self.verify(self.observer, *a[:2], secrets.token_hex(32))["ok"]
        fresh = secrets.token_hex(32)
        assert self.verify(self.observer, *b[:2], fresh)["ok"]
        self.one_current(request, fresh, [old])
        self.record("concurrent renewal issuance leaves one pending challenge and one current credential")

        request, old = self.fixture(); challenge, proof, accepted = self.issue(self.observer, request); assert accepted
        left, right = secrets.token_hex(32), secrets.token_hex(32)
        a, b = self.race(lambda: self.verify(self.first, challenge, proof, left), lambda: self.verify(self.second, challenge, proof, right))
        assert a["ok"] and not b["ok"]
        assert not self.verify(self.observer, challenge, proof, right)["ok"]
        self.one_current(request, left, [old, right])
        self.record("same challenge consumed concurrently: one winner, one denial, replay denied")

        for first_access in [False, True]:
            request, old = self.fixture(); challenge, proof, _ = self.issue(self.observer, request); fresh = secrets.token_hex(32)
            if first_access:
                a, b = self.race(lambda: self.matches(self.first, request, old), lambda: self.verify(self.second, challenge, proof, fresh))
                assert a and b["ok"]
            else:
                a, b = self.race(lambda: self.verify(self.first, challenge, proof, fresh), lambda: self.matches(self.second, request, old))
                assert a["ok"] and not b
            self.one_current(request, fresh, [old])
            self.record("replacement vs protected access: " + ("already-authorized access finishes first" if first_access else "waiting old access denied after commit"))

        for first_revoke in [True, False]:
            request, old = self.fixture(); challenge, proof, _ = self.issue(self.observer, request); fresh = secrets.token_hex(32)
            if first_revoke:
                a, b = self.race(lambda: self.revoke(self.first, request), lambda: self.verify(self.second, challenge, proof, fresh))
                assert a["saved"] and not b["ok"]
            else:
                a, b = self.race(lambda: self.verify(self.first, challenge, proof, fresh), lambda: self.revoke(self.second, request))
                assert a["ok"] and b["saved"]
            assert not self.matches(self.observer, request, old) and not self.matches(self.observer, request, fresh)
            assert not self.issue(self.observer, request)[2]
            self.record("revocation vs renewal: " + ("revoke commits first, renewal denied" if first_revoke else "renewal commits first, replacement then revoked"))

        request, old = self.fixture()
        a, b = self.race(lambda: self.matches(self.first, request, old), lambda: self.revoke(self.second, request))
        assert a and b["saved"] and not self.matches(self.observer, request, old)
        self.record("access vs revocation: in-flight authorization precedes revoke; subsequent access denied")

        request, old = self.fixture(); challenge, proof, _ = self.issue(self.observer, request)
        left, right = secrets.token_hex(32), secrets.token_hex(32)
        a, b = self.race(lambda: self.verify(self.first, challenge, proof, left), lambda: self.verify(self.second, challenge, proof, right), rollback=True)
        assert a["ok"] and b["ok"]  # First response is deliberately rolled back, never committed.
        self.one_current(request, right, [old, left])
        assert scalar(self.observer, "select count(*) from private.commercial_audit where record_id=%s and after_data->>'event'='receipt_renewed'", (str(request),)) == 1
        self.record("rolled-back rotation: waiting retry succeeds, rolled-back credential and audit absent")

        request, old = self.fixture(); challenge, proof, _ = self.issue(self.observer, request); fresh = secrets.token_hex(32)
        a, b = self.race(lambda: self.revoke(self.first, request), lambda: self.verify(self.second, challenge, proof, fresh), rollback=True)
        assert a["saved"] and b["ok"]
        self.one_current(request, fresh, [old])
        assert scalar(self.observer, "select count(*) from private.commercial_audit where record_id=%s and after_data->>'event'='receipt_revoked'", (str(request),)) == 0
        self.record("rolled-back revocation: waiting verified renewal proceeds without a phantom revoke")

        request, old = self.fixture(); challenge, proof, _ = self.issue(self.observer, request); fresh = secrets.token_hex(32)
        self.first.execute("begin"); assert self.verify(self.first, challenge, proof, fresh)["ok"]
        self.second.execute("set lock_timeout='150ms'")
        try:
            self.verify(self.second, challenge, proof, secrets.token_hex(32))
            raise AssertionError("Expected a genuine independent-session lock timeout")
        except psycopg.errors.LockNotAvailable:
            pass
        finally:
            self.second.execute("set lock_timeout='5s'"); self.first.rollback()
        assert self.verify(self.second, challenge, proof, fresh)["ok"]
        self.one_current(request, fresh, [old])
        self.record("lock timeout and rollback: retry consumes the unchanged challenge exactly once")

        request, old = self.fixture(); challenge, proof, _ = self.issue(self.observer, request); fresh = secrets.token_hex(32)
        self.second.execute("begin isolation level repeatable read")
        self.second.execute("select count(*) from pg_class").fetchone()  # Establish a snapshot without private-table grants.
        assert self.verify(self.first, challenge, proof, fresh)["ok"]
        try:
            self.verify(self.second, challenge, proof, secrets.token_hex(32))
            raise AssertionError("Expected stale-snapshot serialization failure")
        except psycopg.errors.SerializationFailure:
            self.second.rollback()
        assert not self.verify(self.second, challenge, proof, secrets.token_hex(32))["ok"]
        self.one_current(request, fresh, [old])
        self.record("repeatable-read serialization failure: whole-transaction retry cannot replay consumption")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--connection-file", type=pathlib.Path, required=True)
    parser.add_argument("--result-file", type=pathlib.Path, required=True)
    args = parser.parse_args()
    config = validate_connection(json.loads(args.connection_file.read_text(encoding="utf-8")))
    test = Verification(config)
    try:
        version = scalar(test.observer, "select version()")
        migrations = bootstrap(test.observer)
        for connection in [test.first, test.second]:
            connection.execute("set role service_role")
            assert scalar(connection, "select current_user") == "service_role"
        test.run()
        result = {"postgresql_version": version, "connections": len(test.pids), "distinct_backend_pids": test.pids,
                  "actor_role": "service_role", "isolation": "READ COMMITTED plus explicit REPEATABLE READ failure/retry case", "migrations": migrations,
                  "receipt_migration_sha256": EXPECTED_HASH, "observed_blocked_overlaps": test.blocked_overlaps,
                  "scenarios": test.results, "platform_services": "inert local Auth/Storage/Vault/Cron/HTTP doubles; no hosted equivalence"}
        args.result_file.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
        print(json.dumps({"passed": len(test.results), "connections": len(test.pids), "distinct_backend_pids": test.pids, "blocked_overlaps": test.blocked_overlaps}))
    finally:
        test.close()


if __name__ == "__main__":
    main()
