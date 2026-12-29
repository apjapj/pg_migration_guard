-- 27_real_corpus.sql: a 124-statement migration corpus classified on every major, plus
-- real-server relfilenode and pg_locks proofs for the corrected answers. Fixtures are exact
-- names under schema app and are dropped at the end.
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;

DROP SCHEMA IF EXISTS app CASCADE;
DROP SCHEMA IF EXISTS archive CASCADE;
CREATE SCHEMA app;
CREATE SCHEMA archive;
CREATE TYPE app.order_status AS ENUM ('new','paid','cancelled');
CREATE TABLE app.customers (id bigint PRIMARY KEY, email text, code text, name text);
INSERT INTO app.customers VALUES (1,'a@example.test','C1','A'),(2,'b@example.test','C2','B');
CREATE TABLE app.orders (
  id bigint, customer_id bigint, code text, note text, legacy text,
  total numeric,
  deleted_at timestamptz, updated_at timestamptz, payload jsonb
);
INSERT INTO app.orders VALUES
 (1,1,'O1','first note','old1',10.00,NULL,now(),'{"a":1}'),
 (2,2,'O2','second note','old2',20.00,NULL,now(),'{"b":2}'),
 (3,1,'O3','third note','old3',30.00,NULL,now(),'{"c":3}');
CREATE INDEX idx_orders_customer ON app.orders(customer_id);
CREATE INDEX idx_orders_old ON app.orders(legacy);
ALTER TABLE app.orders CLUSTER ON idx_orders_customer;
ALTER TABLE app.orders ADD CONSTRAINT orders_customer_fk FOREIGN KEY (customer_id) REFERENCES app.customers(id);
ALTER TABLE app.orders ADD CONSTRAINT orders_customer_ck CHECK (total >= 0);
CREATE TABLE app.products (id bigint, sku text, code text, note text, total numeric);
INSERT INTO app.products VALUES (1,'S1','P1','n1',1),(2,'S2','P2','n2',2);
CREATE UNIQUE INDEX products_pkey_idx ON app.products(id);
CREATE UNIQUE INDEX products_code_idx ON app.products(code);
CREATE TABLE app.repack_target (id bigint PRIMARY KEY, note text, v text);
INSERT INTO app.repack_target SELECT g, 'note '||g, md5(g::text) FROM generate_series(1,1000) g;
CREATE INDEX idx_repack_target_v ON app.repack_target(v);
CREATE TABLE app.accounts (id int, name text);
INSERT INTO app.accounts VALUES (1,'a');
CREATE TABLE app.empty_tbl (id int);
CREATE TABLE app.drop_target (id int);
INSERT INTO app.drop_target VALUES (1);
CREATE UNLOGGED TABLE app.unlogged_tbl (id int);
INSERT INTO app.unlogged_tbl VALUES (1),(2);
CREATE TABLE app.logged_tbl (id int);
INSERT INTO app.logged_tbl VALUES (1),(2);
CREATE TABLE app.ev_parent (id int, created_at date) PARTITION BY RANGE (created_at);
CREATE TABLE app.ev_child (id int, created_at date);
CREATE TABLE app.ev_default_parent (id int, created_at date) PARTITION BY RANGE (created_at);
CREATE TABLE app.ev_default_child (id int, created_at date);
CREATE TABLE app.ev_detach_parent (id int, created_at date) PARTITION BY RANGE (created_at);
CREATE TABLE app.ev_detach_child PARTITION OF app.ev_detach_parent FOR VALUES FROM ('2026-01-01') TO ('2027-01-01');
CREATE TABLE app.ev_detach_parent_def (id int, created_at date) PARTITION BY RANGE (created_at);
CREATE TABLE app.ev_detach_conc_child PARTITION OF app.ev_detach_parent_def FOR VALUES FROM ('2026-01-01') TO ('2027-01-01');
CREATE MATERIALIZED VIEW app.order_totals AS SELECT customer_id, sum(total) total FROM app.orders GROUP BY customer_id;
CREATE UNIQUE INDEX order_totals_customer_idx ON app.order_totals(customer_id);
CREATE FUNCTION app.audit_fn() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RETURN NEW; END $$;
CREATE TRIGGER orders_audit_trg AFTER INSERT ON app.orders FOR EACH ROW EXECUTE FUNCTION app.audit_fn();


CREATE TABLE app.mgc_stable (id int); INSERT INTO app.mgc_stable VALUES (1),(2),(3);
CREATE TABLE app.mgc_vol (id int); INSERT INTO app.mgc_vol VALUES (1),(2),(3);
CREATE TABLE app.mgc_ident (id int); INSERT INTO app.mgc_ident VALUES (1),(2),(3);
CREATE TABLE app.mgc_serial (id int); INSERT INTO app.mgc_serial VALUES (1),(2),(3);
CREATE TABLE app.mgc_stored (id int); INSERT INTO app.mgc_stored VALUES (1),(2),(3);
CREATE TABLE app.mgc_virtual (id int); INSERT INTO app.mgc_virtual VALUES (1),(2),(3);
CREATE TABLE app.mgc_trunc (id int); INSERT INTO app.mgc_trunc VALUES (1),(2);
CREATE TABLE app.mgc_pk (id int); INSERT INTO app.mgc_pk VALUES (1),(2);
CREATE TABLE app.mgc_drop_idx (id int); INSERT INTO app.mgc_drop_idx VALUES (1),(2);

DO $$ BEGIN IF current_setting('server_version_num')::int >= 180000 THEN EXECUTE 'ALTER TABLE app.orders ADD CONSTRAINT orders_note_validate_nn NOT NULL note NOT VALID'; END IF; END $$;

CREATE TEMP TABLE mgc_corpus (id text, kind text, stmt text, expected text, alt_lt15 text, alt_lt18 text, alt_lt19 text);
INSERT INTO mgc_corpus VALUES
('001','add-col-no-default',$c$ALTER TABLE app.orders ADD COLUMN display_name text$c$,'add-column-no-default',NULL,NULL,NULL),
('002','add-col-if-not-exists-quoted',$c$ALTER TABLE "app"."orders" ADD COLUMN IF NOT EXISTS "email" text$c$,'add-column-no-default',NULL,NULL,NULL),
('003','add-col-only-quoted',$c$ALTER TABLE ONLY "app"."orders" ADD COLUMN "tenant_id" bigint$c$,'add-column-no-default',NULL,NULL,NULL),
('004','add-col-const-int',$c$ALTER TABLE app.orders ADD COLUMN retry_count integer DEFAULT 0$c$,'add-column-constant-default',NULL,NULL,NULL),
('005','add-col-const-text-cast',$c$ALTER TABLE app.orders ADD COLUMN status text DEFAULT 'pending'::text$c$,'add-column-constant-default',NULL,NULL,NULL),
('006','add-col-const-bool',$c$ALTER TABLE app.orders ADD COLUMN is_active boolean DEFAULT false$c$,'add-column-constant-default',NULL,NULL,NULL),
('007','add-col-volatile-now',$c$ALTER TABLE app.orders ADD COLUMN created_at timestamptz DEFAULT now()$c$,'add-column-stable-default',NULL,NULL,NULL),
('008','add-col-volatile-uuid',$c$ALTER TABLE app.orders ADD COLUMN token uuid DEFAULT gen_random_uuid()$c$,'add-column-volatile-default',NULL,NULL,NULL),
('009','add-col-current-timestamp',$c$ALTER TABLE app.orders ADD COLUMN imported_at timestamptz DEFAULT current_timestamp$c$,'add-column-stable-default',NULL,NULL,NULL),
('010','add-col-parenthesized-const',$c$ALTER TABLE app.orders ADD COLUMN weight integer DEFAULT (0)$c$,'add-column-constant-default',NULL,NULL,NULL),
('011','add-col-const-not-null',$c$ALTER TABLE app.orders ADD COLUMN priority integer NOT NULL DEFAULT 0$c$,'add-column-constant-default',NULL,NULL,NULL),
('012','add-col-volatile-not-null',$c$ALTER TABLE app.orders ADD COLUMN processed_at timestamptz NOT NULL DEFAULT now()$c$,'add-column-stable-default',NULL,NULL,NULL),
('013','add-col-identity',$c$ALTER TABLE app.orders ADD COLUMN order_id bigint GENERATED ALWAYS AS IDENTITY$c$,'add-column-generated',NULL,NULL,NULL),
('014','add-col-serial',$c$ALTER TABLE app.orders ADD COLUMN seq_id bigserial$c$,'add-column-generated',NULL,NULL,NULL),
('015','add-col-stored-generated',$c$ALTER TABLE app.orders ADD COLUMN total_cents bigint GENERATED ALWAYS AS (total * 100) STORED$c$,'add-column-generated',NULL,NULL,NULL),
('016','add-col-virtual-generated',$c$ALTER TABLE app.orders ADD COLUMN total_cents bigint GENERATED ALWAYS AS (total * 100) VIRTUAL$c$,'add-column-virtual-generated',NULL,'not recognised',NULL),
('017','add-col-collate',$c$ALTER TABLE app.orders ADD COLUMN label text COLLATE "C"$c$,'add-column-no-default',NULL,NULL,NULL),
('018','add-col-not-null-no-default',$c$ALTER TABLE app.empty_tbl ADD COLUMN required_code text NOT NULL$c$,'add-column-no-default',NULL,NULL,NULL),
('019','add-col-multi-action',$c$ALTER TABLE app.orders ADD COLUMN a int, ADD COLUMN b int$c$,'not recognised',NULL,NULL,NULL),
('020','add-pk-unnamed',$c$ALTER TABLE app.orders ADD PRIMARY KEY (id)$c$,'add-primary-key',NULL,NULL,NULL),
('021','add-unique-unnamed',$c$ALTER TABLE app.orders ADD UNIQUE (code)$c$,'add-unique',NULL,NULL,NULL),
('022','add-check-unnamed',$c$ALTER TABLE app.orders ADD CHECK (total >= 0)$c$,'add-check-valid',NULL,NULL,NULL),
('023','add-fk-unnamed',$c$ALTER TABLE app.orders ADD FOREIGN KEY (customer_id) REFERENCES app.customers (id)$c$,'add-foreign-key-valid',NULL,NULL,NULL),
('024','add-check-named-valid',$c$ALTER TABLE app.orders ADD CONSTRAINT orders_total_ck CHECK (total >= 0)$c$,'add-check-valid',NULL,NULL,NULL),
('025','add-check-named-not-valid',$c$ALTER TABLE app.orders ADD CONSTRAINT orders_total_ck CHECK (total >= 0) NOT VALID$c$,'add-check-not-valid',NULL,NULL,NULL),
('026','validate-check',$c$ALTER TABLE app.orders VALIDATE CONSTRAINT orders_customer_ck$c$,'validate-check',NULL,NULL,NULL),
('027','add-fk-named-valid',$c$ALTER TABLE app.orders ADD CONSTRAINT orders_customer_fk2 FOREIGN KEY (customer_id) REFERENCES app.customers (id)$c$,'add-foreign-key-valid',NULL,NULL,NULL),
('028','add-fk-named-not-valid',$c$ALTER TABLE app.orders ADD CONSTRAINT orders_customer_fk2 FOREIGN KEY (customer_id) REFERENCES app.customers (id) NOT VALID$c$,'add-foreign-key-not-valid',NULL,NULL,NULL),
('029','validate-fk',$c$ALTER TABLE app.orders VALIDATE CONSTRAINT orders_customer_fk$c$,'validate-foreign-key',NULL,NULL,NULL),
('030','add-pk-named',$c$ALTER TABLE app.orders ADD CONSTRAINT orders_pkey PRIMARY KEY (id)$c$,'add-primary-key',NULL,NULL,NULL),
('031','add-unique-named',$c$ALTER TABLE app.orders ADD CONSTRAINT orders_code_key UNIQUE (code)$c$,'add-unique',NULL,NULL,NULL),
('032','add-pk-using-index',$c$ALTER TABLE app.products ADD CONSTRAINT products_pk PRIMARY KEY USING INDEX products_pkey_idx$c$,'add-primary-key-using-index',NULL,NULL,NULL),
('033','add-unique-using-index',$c$ALTER TABLE app.products ADD CONSTRAINT products_code_uq UNIQUE USING INDEX products_code_idx$c$,'add-unique-using-index',NULL,NULL,NULL),
('034','add-unique-include',$c$ALTER TABLE app.orders ADD CONSTRAINT orders_code_uq UNIQUE (code) INCLUDE (note)$c$,'add-unique',NULL,NULL,NULL),
('035','add-check-no-inherit',$c$ALTER TABLE app.orders ADD CONSTRAINT orders_total_ck CHECK (total >= 0) NO INHERIT$c$,'add-check-valid',NULL,NULL,NULL),
('036','add-not-null-constraint-pg18',$c$ALTER TABLE app.orders ADD CONSTRAINT orders_note_nn NOT NULL note NOT VALID$c$,'add-not-null-not-valid',NULL,'not recognised',NULL),
('037','add-not-null-unnamed-pg18',$c$ALTER TABLE app.orders ADD NOT NULL note NOT VALID$c$,'add-not-null-not-valid',NULL,'not recognised',NULL),
('038','validate-not-null-pg18',$c$ALTER TABLE app.orders VALIDATE CONSTRAINT orders_note_validate_nn$c$,'validate-not-null',NULL,'not recognised',NULL),
('039','create-index',$c$CREATE INDEX idx_orders_note ON app.orders (note)$c$,'create-index',NULL,NULL,NULL),
('040','create-index-conc-if-not-exists',$c$CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS idx_orders_code ON app.orders USING btree (code) WHERE deleted_at IS NULL$c$,'create-index-concurrently',NULL,NULL,NULL),
('041','create-index-expression-quoted',$c$CREATE INDEX idx_lower_email ON "app"."customers" (lower(email))$c$,'create-index',NULL,NULL,NULL),
('042','create-index-include',$c$CREATE INDEX idx_orders_customer_include ON app.orders (customer_id) INCLUDE (code)$c$,'create-index',NULL,NULL,NULL),
('043','create-index-if-not-exists-only',$c$CREATE INDEX IF NOT EXISTS idx_orders_total ON ONLY app.orders (total)$c$,'create-index',NULL,NULL,NULL),
('044','create-index-gin-expression',$c$CREATE INDEX idx_orders_payload ON app.orders USING gin (to_tsvector('simple', payload))$c$,'create-index',NULL,NULL,NULL),
('045','drop-index',$c$DROP INDEX app.idx_orders_old$c$,'drop-index',NULL,NULL,NULL),
('046','drop-index-conc-if-exists-quoted',$c$DROP INDEX CONCURRENTLY IF EXISTS "app"."idx_orders_customer"$c$,'drop-index-concurrently',NULL,NULL,NULL),
('047','reindex-table',$c$REINDEX TABLE app.orders$c$,'reindex',NULL,NULL,NULL),
('048','reindex-table-conc',$c$REINDEX TABLE CONCURRENTLY app.orders$c$,'reindex-concurrently',NULL,NULL,NULL),
('049','reindex-index',$c$REINDEX INDEX app.idx_orders_customer$c$,'reindex-index',NULL,NULL,NULL),
('050','reindex-index-conc',$c$REINDEX INDEX CONCURRENTLY app.idx_orders_customer$c$,'reindex-index-concurrently',NULL,NULL,NULL),
('051','reindex-verbose-table',$c$REINDEX (VERBOSE) TABLE app.orders$c$,'reindex-verbose-table',NULL,NULL,NULL),
('052','reindex-verbose-table-conc',$c$REINDEX (VERBOSE, CONCURRENTLY) TABLE app.orders$c$,'not recognised',NULL,NULL,NULL),
('053','vacuum-full',$c$VACUUM FULL app.orders$c$,'vacuum-full',NULL,NULL,NULL),
('054','vacuum-full-analyze',$c$VACUUM (FULL, ANALYZE) app.orders$c$,'vacuum-full-options',NULL,NULL,NULL),
('055','cluster-using',$c$CLUSTER app.orders USING idx_orders_customer$c$,'cluster',NULL,NULL,NULL),
('056','cluster-bare',$c$CLUSTER$c$,'cluster-all',NULL,NULL,NULL),
('057','alter-type-varchar',$c$ALTER TABLE app.orders ALTER COLUMN note TYPE varchar(500)$c$,'alter-column-type',NULL,NULL,NULL),
('058','alter-type-using',$c$ALTER TABLE app.orders ALTER COLUMN payload TYPE text USING payload::text$c$,'alter-column-type',NULL,NULL,NULL),
('059','set-not-null',$c$ALTER TABLE app.orders ALTER COLUMN note SET NOT NULL$c$,'set-not-null',NULL,NULL,NULL),
('060','drop-not-null',$c$ALTER TABLE app.orders ALTER COLUMN note DROP NOT NULL$c$,'not recognised',NULL,NULL,NULL),
('061','set-default',$c$ALTER TABLE app.orders ALTER COLUMN total SET DEFAULT 0$c$,'not recognised',NULL,NULL,NULL),
('062','rename-column',$c$ALTER TABLE app.orders RENAME COLUMN note TO memo$c$,'rename-column',NULL,NULL,NULL),
('063','rename-table',$c$ALTER TABLE app.orders RENAME TO orders_legacy$c$,'rename-table',NULL,NULL,NULL),
('064','drop-column',$c$ALTER TABLE app.orders DROP COLUMN legacy$c$,'drop-column',NULL,NULL,NULL),
('065','drop-column-if-exists-cascade',$c$ALTER TABLE app.orders DROP COLUMN IF EXISTS legacy CASCADE$c$,'drop-column',NULL,NULL,NULL),
('066','drop-column-if-exists-restrict',$c$ALTER TABLE app.orders DROP COLUMN IF EXISTS old_col RESTRICT$c$,'drop-column',NULL,NULL,NULL),
('067','truncate',$c$TRUNCATE TABLE app.orders$c$,'truncate',NULL,NULL,NULL),
('068','truncate-restart-identity',$c$TRUNCATE app.orders RESTART IDENTITY$c$,'truncate-restart-identity',NULL,NULL,NULL),
('069','truncate-cascade',$c$TRUNCATE TABLE app.orders CASCADE$c$,'truncate-cascade',NULL,NULL,NULL),
('070','drop-table',$c$DROP TABLE app.drop_target$c$,'drop-table',NULL,NULL,NULL),
('071','drop-table-cascade',$c$DROP TABLE IF EXISTS app.orders CASCADE$c$,'drop-table-cascade',NULL,NULL,NULL),
('072','create-trigger',$c$CREATE TRIGGER trg_orders_audit AFTER INSERT ON app.orders FOR EACH ROW EXECUTE FUNCTION app.audit_fn()$c$,'create-trigger',NULL,NULL,NULL),
('073','create-or-replace-trigger',$c$CREATE OR REPLACE TRIGGER trg_orders_audit AFTER INSERT ON app.orders FOR EACH ROW EXECUTE FUNCTION app.audit_fn()$c$,'create-trigger',NULL,NULL,NULL),
('074','attach-partition',$c$ALTER TABLE app.ev_parent ATTACH PARTITION app.ev_child FOR VALUES FROM ('2026-01-01') TO ('2027-01-01')$c$,'attach-partition',NULL,NULL,NULL),
('075','attach-partition-default',$c$ALTER TABLE app.ev_default_parent ATTACH PARTITION app.ev_default_child DEFAULT$c$,'attach-partition-default',NULL,NULL,NULL),
('076','detach-partition',$c$ALTER TABLE app.ev_detach_parent DETACH PARTITION app.ev_detach_child$c$,'detach-partition',NULL,NULL,NULL),
('077','detach-partition-conc',$c$ALTER TABLE app.ev_detach_parent_def DETACH PARTITION app.ev_detach_conc_child CONCURRENTLY$c$,'detach-partition-concurrently',NULL,NULL,NULL),
('078','alter-type-add-value',$c$ALTER TYPE app.order_status ADD VALUE 'refunded'$c$,'alter-type-add-value',NULL,NULL,NULL),
('079','alter-type-add-value-if-not-exists',$c$ALTER TYPE app.order_status ADD VALUE IF NOT EXISTS 'refunded'$c$,'alter-type-add-value-if-not-exists',NULL,NULL,NULL),
('080','alter-type-add-value-before',$c$ALTER TYPE app.order_status ADD VALUE 'refunded' BEFORE 'cancelled'$c$,'alter-type-add-value-ordered',NULL,NULL,NULL),
('081','set-tablespace',$c$ALTER TABLE app.orders SET TABLESPACE mg_ts$c$,'set-tablespace',NULL,NULL,NULL),
('082','set-logged',$c$ALTER TABLE app.unlogged_tbl SET LOGGED$c$,'set-logged',NULL,NULL,NULL),
('083','set-unlogged',$c$ALTER TABLE app.logged_tbl SET UNLOGGED$c$,'set-unlogged',NULL,NULL,NULL),
('084','refresh-matview',$c$REFRESH MATERIALIZED VIEW app.order_totals$c$,'refresh-materialized-view',NULL,NULL,NULL),
('085','refresh-matview-conc',$c$REFRESH MATERIALIZED VIEW CONCURRENTLY app.order_totals$c$,'refresh-materialized-view-concurrently',NULL,NULL,NULL),
('086','drop-constraint',$c$ALTER TABLE app.orders DROP CONSTRAINT orders_customer_fk$c$,'drop-constraint',NULL,NULL,NULL),
('087','drop-constraint-if-exists-cascade',$c$ALTER TABLE app.orders DROP CONSTRAINT IF EXISTS orders_customer_fk CASCADE$c$,'drop-constraint',NULL,NULL,NULL),
('088','alter-table-if-exists-add-col',$c$ALTER TABLE IF EXISTS app.orders ADD COLUMN IF NOT EXISTS source text$c$,'add-column-no-default',NULL,NULL,NULL),
('089','alter-table-if-exists-drop-col',$c$ALTER TABLE IF EXISTS app.orders DROP COLUMN IF EXISTS legacy$c$,'drop-column',NULL,NULL,NULL),
('090','create-table',$c$CREATE TABLE app.new_orders (id bigint PRIMARY KEY, customer_id bigint NOT NULL, total numeric DEFAULT 0)$c$,'not recognised',NULL,NULL,NULL),
('091','drop-trigger',$c$DROP TRIGGER IF EXISTS orders_audit_trg ON app.orders$c$,'not recognised',NULL,NULL,NULL),
('092','enable-trigger',$c$ALTER TABLE app.orders ENABLE TRIGGER orders_audit_trg$c$,'not recognised',NULL,NULL,NULL),
('093','set-data-type',$c$ALTER TABLE app.orders ALTER COLUMN note SET DATA TYPE varchar(500)$c$,'not recognised',NULL,NULL,NULL),
('094','set-schema',$c$ALTER TABLE app.orders SET SCHEMA archive$c$,'not recognised',NULL,NULL,NULL),
('095','create-sequence',$c$CREATE SEQUENCE app.orders_seq START WITH 1 INCREMENT BY 1$c$,'not recognised',NULL,NULL,NULL),
('096','create-view',$c$CREATE VIEW app.orders_v AS SELECT id, total FROM app.orders$c$,'not recognised',NULL,NULL,NULL),
('097','drop-view',$c$DROP VIEW IF EXISTS app.orders_v$c$,'not recognised',NULL,NULL,NULL),
('098','comment-on-column',$c$COMMENT ON COLUMN app.orders.note IS 'free text'$c$,'not recognised',NULL,NULL,NULL),
('099','repack-plain',$c$REPACK app.repack_target$c$,'repack',NULL,NULL,'not recognised'),
('100','repack-conc',$c$REPACK (CONCURRENTLY) app.repack_target$c$,'repack-concurrently',NULL,NULL,'not recognised'),
('101','repack-verbose-analyze',$c$REPACK (VERBOSE, ANALYZE) app.repack_target$c$,'repack',NULL,NULL,'not recognised'),
('102','repack-using-index',$c$REPACK app.repack_target USING INDEX idx_repack_target_v$c$,'repack',NULL,NULL,'not recognised'),
('103','repack-conc-using-index',$c$REPACK (CONCURRENTLY) app.repack_target USING INDEX idx_repack_target_v$c$,'repack-concurrently',NULL,NULL,'not recognised'),
('104','repack-conc-columns',$c$REPACK (CONCURRENTLY, ANALYZE) app.repack_target (id, note)$c$,'repack-concurrently',NULL,NULL,'not recognised'),
('105','add-col-const-not-null-if',$c$ALTER TABLE app.orders ADD COLUMN IF NOT EXISTS attempt integer NOT NULL DEFAULT 0$c$,'add-column-constant-default',NULL,NULL,NULL),
('106','add-col-const-typed',$c$ALTER TABLE app.orders ADD COLUMN stage varchar(20) DEFAULT 'new'::varchar(20)$c$,'add-column-constant-default',NULL,NULL,NULL),
('107','create-index-nulls-not-distinct',$c$CREATE UNIQUE INDEX idx_orders_code_nnd ON app.orders (code) NULLS NOT DISTINCT$c$,'create-index','not recognised',NULL,NULL),
('108','alter-constraint-deferrable',$c$ALTER TABLE app.orders ALTER CONSTRAINT orders_customer_fk DEFERRABLE INITIALLY DEFERRED$c$,'not recognised',NULL,NULL,NULL),
('109','exclude-constraint',$c$ALTER TABLE app.orders ADD CONSTRAINT orders_excl EXCLUDE USING gist (code WITH =)$c$,'not recognised',NULL,NULL,NULL),
('110','add-col-default-0-not-null',$c$ALTER TABLE app.orders ADD COLUMN archived boolean DEFAULT false NOT NULL$c$,'add-column-constant-default',NULL,NULL,NULL),
('111','add-col-stable-current-date',$c$ALTER TABLE app.orders ADD COLUMN as_of date DEFAULT current_date$c$,'add-column-stable-default',NULL,NULL,NULL),
('112','add-col-stable-statement-ts',$c$ALTER TABLE app.orders ADD COLUMN stmt_at timestamptz DEFAULT statement_timestamp()$c$,'add-column-stable-default',NULL,NULL,NULL),
('113','add-col-volatile-random',$c$ALTER TABLE app.orders ADD COLUMN rand_score float8 DEFAULT random()$c$,'add-column-volatile-default',NULL,NULL,NULL),
('114','add-col-volatile-clock',$c$ALTER TABLE app.orders ADD COLUMN clock_at timestamptz DEFAULT clock_timestamp()$c$,'add-column-volatile-default',NULL,NULL,NULL),
('115','add-col-identity-by-default',$c$ALTER TABLE app.orders ADD COLUMN alt_id bigint GENERATED BY DEFAULT AS IDENTITY$c$,'add-column-generated',NULL,NULL,NULL),
('116','add-col-inline-unique',$c$ALTER TABLE app.orders ADD COLUMN slug text UNIQUE$c$,'not recognised',NULL,NULL,NULL),
('117','add-col-inline-fk',$c$ALTER TABLE app.orders ADD COLUMN customer_ref bigint REFERENCES app.customers (id)$c$,'not recognised',NULL,NULL,NULL),
('118','add-col-inline-check',$c$ALTER TABLE app.orders ADD COLUMN positive_total numeric CHECK (positive_total >= 0)$c$,'not recognised',NULL,NULL,NULL),
('119','add-col-const-negative',$c$ALTER TABLE app.orders ADD COLUMN delta integer DEFAULT -1$c$,'add-column-constant-default',NULL,NULL,NULL),
('120','add-col-const-cast-varchar',$c$ALTER TABLE app.orders ADD COLUMN state varchar(20) DEFAULT 'new'::varchar(20)$c$,'add-column-constant-default',NULL,NULL,NULL),
('121','add-not-null-valid-named',$c$ALTER TABLE app.orders ADD CONSTRAINT orders_note_nn_valid NOT NULL note$c$,'add-not-null-valid',NULL,'not recognised',NULL),
('122','add-not-null-valid-unnamed',$c$ALTER TABLE app.orders ADD NOT NULL note$c$,'add-not-null-valid',NULL,'not recognised',NULL),
('123','repack-plain-analyze',$c$REPACK (ANALYZE) app.repack_target$c$,'repack',NULL,NULL,'not recognised'),
('124','repack-plain-columns-analyze',$c$REPACK (ANALYZE) app.repack_target (id, note)$c$,'repack',NULL,NULL,'not recognised');

SELECT plan(138);

SELECT is(g.form,
          CASE
            WHEN current_setting('server_version_num')::int < 150000 AND c.alt_lt15 IS NOT NULL THEN c.alt_lt15
            WHEN current_setting('server_version_num')::int < 180000 AND c.alt_lt18 IS NOT NULL THEN c.alt_lt18
            WHEN current_setting('server_version_num')::int < 190000 AND c.alt_lt19 IS NOT NULL THEN c.alt_lt19
            ELSE c.expected
          END,
          c.id || ' ' || c.kind)
  FROM mgc_corpus c
  CROSS JOIN LATERAL migration_guard(c.stmt) g
 ORDER BY c.id;

SELECT ok((
    SELECT count(*)
      FROM mgc_corpus c
      CROSS JOIN LATERAL migration_guard(c.stmt) g
      CROSS JOIN LATERAL migration_guard_script(c.stmt) s
     WHERE NOT (s.form = g.form
                OR (g.form = 'not recognised' AND s.form = 'not established'))
) = 0, 'migration_guard_script agrees with migration_guard for every corpus statement');

CREATE TEMP TABLE mgc_before AS
SELECT (SELECT relfilenode FROM pg_class WHERE oid='app.mgc_stable'::regclass) AS stable_rel,
       (SELECT relfilenode FROM pg_class WHERE oid='app.mgc_vol'::regclass) AS vol_rel,
       (SELECT relfilenode FROM pg_class WHERE oid='app.mgc_ident'::regclass) AS ident_rel,
       (SELECT relfilenode FROM pg_class WHERE oid='app.mgc_serial'::regclass) AS serial_rel,
       (SELECT relfilenode FROM pg_class WHERE oid='app.mgc_stored'::regclass) AS stored_rel,
       (SELECT relfilenode FROM pg_class WHERE oid='app.mgc_virtual'::regclass) AS virtual_rel,
       (SELECT relfilenode FROM pg_class WHERE oid='app.mgc_trunc'::regclass) AS trunc_rel;

ALTER TABLE app.mgc_stable ADD COLUMN stable_ts timestamptz DEFAULT now();
ALTER TABLE app.mgc_vol ADD COLUMN r float8 DEFAULT random();
ALTER TABLE app.mgc_ident ADD COLUMN seq bigint GENERATED ALWAYS AS IDENTITY;
ALTER TABLE app.mgc_serial ADD COLUMN seq bigserial;
ALTER TABLE app.mgc_stored ADD COLUMN twice int GENERATED ALWAYS AS (id * 2) STORED;
DO $$
BEGIN
    IF current_setting('server_version_num')::int >= 180000 THEN
        EXECUTE 'ALTER TABLE app.mgc_virtual ADD COLUMN twice int GENERATED ALWAYS AS (id * 2) VIRTUAL';
    END IF;
END
$$;
TRUNCATE app.mgc_trunc;

SELECT ok(
    (SELECT relfilenode FROM pg_class WHERE oid='app.mgc_stable'::regclass)
      = (SELECT stable_rel FROM mgc_before)
    AND (SELECT form FROM migration_guard('ALTER TABLE app.mgc_stable ADD COLUMN stable_ts timestamptz DEFAULT now()')) = 'add-column-stable-default'
    AND (SELECT rewrites FROM migration_guard('ALTER TABLE app.mgc_stable ADD COLUMN stable_ts timestamptz DEFAULT now()')) = 'no',
    'stable now() default keeps the table relfilenode and is recorded as no rewrite');
SELECT ok(
    (SELECT relfilenode FROM pg_class WHERE oid='app.mgc_vol'::regclass)
      <> (SELECT vol_rel FROM mgc_before),
    'volatile random() default rewrites the table relfilenode');
SELECT ok(
    (SELECT relfilenode FROM pg_class WHERE oid='app.mgc_ident'::regclass)
      <> (SELECT ident_rel FROM mgc_before),
    'identity ADD COLUMN rewrites the table relfilenode');
SELECT ok(
    (SELECT relfilenode FROM pg_class WHERE oid='app.mgc_serial'::regclass)
      <> (SELECT serial_rel FROM mgc_before),
    'serial ADD COLUMN rewrites the table relfilenode');
SELECT ok(
    (SELECT relfilenode FROM pg_class WHERE oid='app.mgc_stored'::regclass)
      <> (SELECT stored_rel FROM mgc_before),
    'stored generated ADD COLUMN rewrites the table relfilenode');
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int >= 180000 THEN
        (SELECT relfilenode FROM pg_class WHERE oid='app.mgc_virtual'::regclass)
          = (SELECT virtual_rel FROM mgc_before)
        AND (SELECT form FROM migration_guard('ALTER TABLE app.mgc_virtual ADD COLUMN twice int GENERATED ALWAYS AS (id * 2) VIRTUAL')) = 'add-column-virtual-generated'
    ELSE
        (SELECT form FROM migration_guard('ALTER TABLE app.mgc_virtual ADD COLUMN twice int GENERATED ALWAYS AS (id * 2) VIRTUAL')) = 'not recognised'
    END,
    'virtual generated ADD COLUMN keeps the relfilenode on 18+ and is refused before 18');
SELECT ok(
    (SELECT relfilenode FROM pg_class WHERE oid='app.mgc_trunc'::regclass)
      <> (SELECT trunc_rel FROM mgc_before)
    AND (SELECT rewrites FROM migration_guard('TRUNCATE app.mgc_trunc')) = 'yes',
    'TRUNCATE replaces the relfilenode and is recorded as a rewrite');

SELECT dblink_connect('mgc_pk_exec', format('dbname=%s', current_database()));
SELECT dblink_exec('mgc_pk_exec', 'BEGIN; ALTER TABLE app.mgc_pk ADD PRIMARY KEY (id);');
SELECT ok(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'app.mgc_pk'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND granted) >= 1
    AND (SELECT form FROM migration_guard('ALTER TABLE app.mgc_pk ADD PRIMARY KEY (id)')) = 'add-primary-key',
    'unnamed ADD PRIMARY KEY is add-primary-key and took ACCESS EXCLUSIVE');
SELECT dblink_exec('mgc_pk_exec', 'ROLLBACK');
SELECT dblink_disconnect('mgc_pk_exec');

CREATE INDEX mgc_drop_idx_id_idx ON app.mgc_drop_idx(id);
CREATE INDEX mgc_drop_conc_idx ON app.mgc_drop_idx(id);
SELECT dblink_connect('mgc_drop_hold', format('dbname=%s', current_database()));
SELECT dblink_exec('mgc_drop_hold', 'BEGIN; LOCK TABLE app.mgc_drop_idx IN ACCESS SHARE MODE;');
SELECT ok(
    (SELECT blocker_count FROM migration_guard('DROP INDEX app.mgc_drop_idx_id_idx')) >= 1
    AND (SELECT would_wait FROM migration_guard('DROP INDEX app.mgc_drop_idx_id_idx')),
    'DROP INDEX reports a blocker on its table, not only on the index');
SELECT dblink_exec('mgc_drop_hold', 'ROLLBACK');
SELECT dblink_disconnect('mgc_drop_hold');
SELECT dblink_connect('mgc_drop_hold', format('dbname=%s', current_database()));
SELECT dblink_exec('mgc_drop_hold', 'BEGIN; LOCK TABLE app.mgc_drop_idx IN SHARE MODE;');
SELECT ok(
    (SELECT blocker_count FROM migration_guard('DROP INDEX CONCURRENTLY app.mgc_drop_conc_idx')) >= 1
    AND (SELECT would_wait FROM migration_guard('DROP INDEX CONCURRENTLY app.mgc_drop_conc_idx')),
    'DROP INDEX CONCURRENTLY reports a blocker on its table');
SELECT dblink_exec('mgc_drop_hold', 'ROLLBACK');
SELECT dblink_disconnect('mgc_drop_hold');

SELECT dblink_connect('mgc_cluster_hold', format('dbname=%s', current_database()));
SELECT dblink_exec('mgc_cluster_hold', 'BEGIN; LOCK TABLE app.orders IN ACCESS SHARE MODE;');
SELECT ok(
    (SELECT blocker_count FROM migration_guard('CLUSTER')) >= 1
    AND (SELECT would_wait FROM migration_guard('CLUSTER')),
    'bare CLUSTER reports a live blocker on a marked clustered table');
SELECT dblink_exec('mgc_cluster_hold', 'ROLLBACK');
SELECT dblink_disconnect('mgc_cluster_hold');

SELECT ok(
    (SELECT form FROM migration_guard('ALTER TABLE app.orders ADD COLUMN slug text UNIQUE')) = 'not recognised'
    AND (SELECT detail FROM migration_guard('ALTER TABLE app.orders ADD COLUMN slug text UNIQUE')) LIKE '%inline column constraint%',
    'ADD COLUMN with an inline constraint is refused rather than guessed');
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE IF EXISTS app.orders ADD COLUMN IF NOT EXISTS source text')),
    'add-column-no-default',
    'ALTER TABLE IF EXISTS uses the same reviewed form');


DROP TABLE app.mgc_stable, app.mgc_vol, app.mgc_ident, app.mgc_serial, app.mgc_stored, app.mgc_virtual, app.mgc_trunc, app.mgc_pk, app.mgc_drop_idx CASCADE;
DROP SCHEMA IF EXISTS app CASCADE;
DROP SCHEMA IF EXISTS archive CASCADE;

