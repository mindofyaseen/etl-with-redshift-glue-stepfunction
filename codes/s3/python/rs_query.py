# rs_query.py — Python Shell, Python 3.6 Glue — FINAL VERSION
#
# FIX: replaced naive raw_sql.split(';') with a proper state-machine splitter.
#
# The original split(';') fractured any SQL statement that contained a semicolon
# anywhere in its text — including inside:
#   -- line comments   (e.g. "-- returns digits; cast to INT")
#   '...' strings      (e.g. TABLE PROPERTIES ('key' = 'val;other'))
#   inline comments    (e.g. "col VARCHAR(10),  -- was asin; now country")
#
# The state machine below tracks three states:
#   NORMAL       — semicolons here are real statement terminators
#   LINE_COMMENT — text after -- until newline; semicolons are ignored
#   STRING       — text inside '...'; semicolons are ignored; '' = escaped quote
#
# This makes the runner robust to any future SQL additions without requiring
# authors to manually audit their comments for stray semicolons.
 
import sys
import json
import boto3
import pgdb
from awsglue.utils import getResolvedOptions
 
 
def split_sql_statements(sql):
    """
    Split a SQL string into individual statements on semicolons,
    correctly ignoring semicolons inside -- line comments and '...' strings.
 
    Returns a list of non-empty statement strings (without trailing semicolons).
    """
    statements = []
    current = []
    i = 0
    n = len(sql)
 
    while i < n:
        ch = sql[i]
 
        # ── LINE COMMENT: consume from -- to end of line ──────────────────
        if ch == '-' and i + 1 < n and sql[i + 1] == '-':
            j = i
            while j < n and sql[j] != '\n':
                j += 1
            current.append(sql[i:j])   # keep comment text in the statement
            i = j
            continue
 
        # ── SINGLE-QUOTED STRING: consume '...' honouring '' escape ───────
        if ch == "'":
            j = i + 1
            while j < n:
                if sql[j] == "'" and j + 1 < n and sql[j + 1] == "'":
                    j += 2             # escaped quote — not end of string
                elif sql[j] == "'":
                    j += 1             # real closing quote
                    break
                else:
                    j += 1
            current.append(sql[i:j])
            i = j
            continue
 
        # ── STATEMENT TERMINATOR (only reached in NORMAL state) ───────────
        if ch == ';':
            stmt = ''.join(current).strip()
            if stmt:
                statements.append(stmt)
            current = []
            i += 1
            continue
 
        current.append(ch)
        i += 1
 
    # trailing statement without a terminator (uncommon but handle it)
    stmt = ''.join(current).strip()
    if stmt:
        statements.append(stmt)
 
    return statements
 
 
# ── 1. Get job arguments ──────────────────────────────────────────────────────
args = getResolvedOptions(
    sys.argv,
    ['db_host', 'db_name', 'db_port', 'secret_name', 'bucket', 'file']
)
db_host     = args['db_host']
db_name     = args['db_name']
db_port     = int(args['db_port'])
secret_name = args['secret_name']
bucket      = args['bucket']
sql_file    = args['file']
 
print("[INFO] Target: {}:{}/{}".format(db_host, db_port, db_name))
print("[INFO] SQL file: s3://{}/{}".format(bucket, sql_file))
 
# ── 2. Fetch credentials from Secrets Manager ─────────────────────────────────
print("[INFO] Fetching credentials from Secrets Manager...")
try:
    sm_client = boto3.client('secretsmanager')
    secret_response = sm_client.get_secret_value(SecretId=secret_name)
    creds       = json.loads(secret_response['SecretString'])
    db_user     = creds['username']
    db_password = creds['password']
    print("[INFO] Credentials retrieved successfully.")
except Exception as e:
    print("[ERROR] Failed to retrieve secret '{}': {}".format(secret_name, e))
    raise
 
# ── 3. Read SQL file from S3 ──────────────────────────────────────────────────
print("[INFO] Reading SQL from s3://{}/{}...".format(bucket, sql_file))
try:
    s3      = boto3.client('s3')
    obj     = s3.get_object(Bucket=bucket, Key=sql_file)
    raw_sql = obj['Body'].read().decode('utf-8')
    print("[INFO] SQL file read ({} characters).".format(len(raw_sql)))
except Exception as e:
    print("[ERROR] Failed to read s3://{}/{}: {}".format(bucket, sql_file, e))
    raise
 
# ── 4. Parse SQL statements with the state-machine splitter ──────────────────
sql_statements = split_sql_statements(raw_sql)
print("[INFO] Found {} SQL statement(s) to execute.".format(len(sql_statements)))
 
# ── 5. Connect using pgdb ─────────────────────────────────────────────────────
print("[INFO] Connecting to Redshift...")
try:
    con = pgdb.connect(
        host     = "{}:{}".format(db_host, db_port),
        database = db_name,
        user     = db_user,
        password = db_password
    )
    print("[INFO] Connected successfully.")
except Exception as e:
    print("[ERROR] Connection failed: {}".format(e))
    raise
 
# ── 6. Execute each SQL statement ─────────────────────────────────────────────
cursor  = con.cursor()
results = []
 
for i, sql in enumerate(sql_statements, start=1):
    full_sql = sql + ';'
    print("[INFO] Executing statement {}/{}...".format(i, len(sql_statements)))
    print("[DEBUG] SQL preview: {}...".format(full_sql[:120].replace('\n', ' ')))
    try:
        cursor.execute(full_sql)
        con.commit()                        # commit after every statement
        try:
            rows = cursor.fetchall()
            print("[INFO] Statement {} done — {} row(s) returned.".format(i, len(rows)))
            results.append(rows)
        except Exception:
            # No result set — normal for TRUNCATE, INSERT, UNLOAD, DDL
            print("[INFO] Statement {} done — no result set (DML/DDL).".format(i))
            results.append(None)
    except Exception as e:
        print("[ERROR] Statement {} failed: {}".format(i, e))
        con.rollback()
        cursor.close()
        con.close()
        raise
 
# ── 7. Clean up ───────────────────────────────────────────────────────────────
cursor.close()
con.close()
print("[INFO] Connection closed.")
print("[INFO] All {} statement(s) executed successfully.".format(len(sql_statements)))
print("[INFO] Results: {}".format(results))
