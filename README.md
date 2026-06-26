# AWS Data Pipeline — Complete Beginner's Setup Guide

> Step-by-step instructions using the AWS Console (GUI)

## What You'll Build

A fully automated data pipeline on AWS that:

- Ingests raw CSV files from a dedicated S3 raw data bucket
- Processes and transforms them using AWS Glue (Python/Shell jobs)
- Loads results into Amazon Redshift for structured storage
- Exports processed data to a separate S3 output bucket
- Visualizes data in AWS QuickSight for end users
- Alerts your team via SNS if anything goes wrong

**Who is this for?** Complete beginners with no prior AWS experience. Every step includes exactly where to click, what to type, and what to expect.

**Estimated setup time:** 3–5 hours

---

## Prerequisites

1. An AWS account (free tier is sufficient to start)
2. A credit card linked to your AWS account (required even for free tier)
3. A computer with a modern web browser (Chrome or Firefox recommended)
4. Basic understanding of what a database is (tables, rows, columns) — no coding experience required

---

## Architecture Overview

Think of it like an assembly line in a factory:

| Step | Service | What Happens |
|------|---------|--------------|
| 0 | S3 (Raw Data) | Your raw CSV source file is uploaded here — the pipeline's entry point. Raw data is never overwritten and can be reprocessed at any time. |
| 1 | S3 (Scripts) | Your Python/Shell processing scripts are stored here. Code only. |
| 2 | Step Functions | Acts as the orchestrator — decides what runs, in what order, and what to do on failure. |
| 3a | Glue (Success) | If the Glue job succeeds, CSV data is read, transformed, and results flow to Redshift. |
| 3b | SNS (Failure) | If the Glue job fails, Step Functions sends an alert via email. |
| 4 | Redshift | Your data warehouse. Processed data lands here in structured tables for fast querying. |
| 5 | S3 (Processed) | Redshift unloads a copy of processed data to a second S3 bucket for archiving. |
| 6 | QuickSight | Connects to processed S3 data and builds interactive dashboards for business users. |
| 7 | End User | Business users log into QuickSight to view dashboards — no SQL knowledge required. |

**Background security infrastructure:**
- **VPC** — Keeps Redshift in a private network, not exposed to the internet
- **IAM Roles** — Controls which AWS services can talk to each other
- **Secrets Manager** — Stores database credentials securely, never hardcoded

---

## Phase 1: Create S3 Buckets

We need three S3 buckets: one for scripts (code), one for raw CSV input, and one for processed output. Separating them keeps the pipeline clean, secure, and easy to reprocess.

> **S3 Naming Rules:** Bucket names must be globally unique across all AWS accounts worldwide. Use lowercase, 3–63 characters, letters/numbers/hyphens only. Add your initials and a date to make them unique.

### Step 1.1 — Create the Scripts Bucket

1. In the top search bar, type **S3** and click it.
2. Click **Create bucket**.
3. Bucket name: `datapipeline-scripts-[your-initials]-[YYYYMMDD]`
4. Select the same region you've been using (e.g., US East N. Virginia).
5. Leave "Block all public access" **checked** — this is critical for security.
6. Click **Create bucket**.

### Step 1.2 — Create the Raw Data Bucket

1. Click **Create bucket** again.
2. Bucket name: `datapipeline-raw-[your-initials]-[YYYYMMDD]`
3. Same region, "Block all public access" checked.
4. Click **Create bucket**.

### Step 1.3 — Create the Processed Data Bucket

1. Click **Create bucket** again.
2. Bucket name: `datapipeline-processed-[your-initials]-[YYYYMMDD]`
3. Same region, "Block all public access" checked.
4. Click **Create bucket**.

### Step 1.4 — Upload Files to the Correct Buckets

**Raw data bucket** — Upload your `amazonreviews.csv` source file here.

**Scripts bucket** (`etl-redshift-scriptbucket-mhs`) — Upload with the following folder structure:

```
etl-redshift-scriptbucket-mhs/
├── sql/
│   ├── reviewsschema.sql
│   ├── etl.sql
│   └── topreviews.sql
└── python/
    ├── rs_query.py
    └── redshift_module-0.1-py3.6.egg
```

To create folders in S3: click **Create folder**, name it (`sql` or `python`), and click **Create folder** before uploading files.

> ⚠️ **One-time schema setup:** After Redshift Serverless is ready (Phase 5), open **Redshift Query Editor v2** and run `reviewsschema.sql` manually **once**. This creates the external schema pointing to your raw S3 bucket and the internal `public.reviews` table. The Step Functions pipeline does **not** run this file automatically — it only runs `etl.sql` and `topreviews.sql` on each execution.

---

## Phase 2: Store Credentials in Secrets Manager

Never store passwords in code or config files. AWS Secrets Manager keeps them encrypted and secure.

1. In the top search bar, type **Secrets Manager** and click it.
2. Click **Store a new secret**.
3. Under "Secret type", select **Other type of secret**.

   > ⚠️ Do NOT select "Credentials for Amazon Redshift data warehouse" — that requires a Redshift cluster to already exist and will error. Selecting "Other type of secret" lets us store credentials now as simple key-value pairs.

4. Under "Key/value pairs", add two rows:
   - **Row 1:** Key = `username` | Value = `admin`
   - **Row 2:** Key = `password` | Value = a strong password (12+ characters, mixed letters, numbers, and symbols)
5. Leave the encryption key as default (`aws/secretsmanager`). Click **Next**.
6. Name the secret: `datapipeline/redshift/credentials`
7. Add a description: `Redshift admin credentials for the data pipeline project`
8. Click **Next → Next → Store**.
9. Copy the **Secret ARN** from the confirmation page — you'll need it later.

> 📝 Write down your password somewhere safe. You'll use it again in Phase 5.

---

## Phase 3: Set Up SNS for Failure Alerts

SNS (Simple Notification Service) sends email alerts when your Glue jobs fail — your early warning system. We set this up early so the Topic ARN is ready when we configure Step Functions later.

1. In the top search bar, type **SNS** and click it.
2. Click **Create topic**.
   - Type: **Standard**
   - Name: `DataPipeline-JobFailures`
   - Display name: `DataPipeline Alerts`
3. Click **Create topic**, then **Create subscription**.
   - Protocol: **Email**
   - Endpoint: Your email address
4. Click **Create subscription**.
5. Check your inbox for a confirmation email and click **Confirm subscription**.
6. Back in the SNS console, verify the subscription status shows **Confirmed**.
7. Copy the **Topic ARN** from the topic page — you'll need it in Phase 9. It looks like:
   `arn:aws:sns:us-east-1:914216784354:redshift-sns-topic`

---

## Phase 4: Set Up IAM Roles (Permissions)

IAM (Identity and Access Management) controls which AWS services can communicate. We create three roles: one for Glue, one for Redshift, and one for Step Functions.

### Step 4.1 — Create the Glue IAM Role

1. Go to [https://console.aws.amazon.com](https://console.aws.amazon.com) and log in.
2. In the top search bar, type **IAM** and click it.
3. In the left sidebar, click **Roles**, then click **Create role**.
4. Under "Trusted entity type", select **AWS service**.
5. Under "Use case", scroll down and select **Glue**, then click **Next**.
6. Attach these policies (search for each and check the checkbox):
   - `AmazonS3FullAccess`
   - `AWSGlueServiceRole`
   - `SecretsManagerReadWrite`
7. Click **Next**, name the role `DataPipeline-GlueRole`, and click **Create role**.

> ✅ **Checkpoint:** You should see `DataPipeline-GlueRole` in your IAM Roles list. Refresh the page if not.

### Step 4.2 — Create the Redshift IAM Role

1. Click **Create role** again.
2. Select **AWS service**, then choose **Redshift - Customizable**.
3. Click **Next** and attach: `AmazonS3FullAccess`, `AWSGlueServiceRole`.
4. Name it `DataPipeline-RedshiftRole` and click **Create role**.

### Step 4.3 — Create the Step Functions IAM Role

1. Click **Create role** again.
2. Select **AWS service**, then choose **Step Functions**.
3. Click **Next** and attach: `AWSGlueConsoleFullAccess`.
4. Name it `DataPipeline-StepFunctionsRole` and click **Create role**.

---

## Phase 5: VPC — Not Required for Serverless Redshift

Because we're using **Amazon Redshift Serverless** (not a provisioned cluster), you do **not** need to manually create VPCs, private subnets, or subnet groups. Redshift Serverless manages all of that automatically.

**Skip all steps in this phase and proceed directly to Phase 6.**

---

## Phase 6: Set Up Amazon Redshift Serverless

Redshift Serverless is the easiest way to get started. Unlike a provisioned cluster, you don't choose node types or manage capacity. It scales automatically and you only pay for what you use.

### Step 6.1 — Create Redshift Serverless Namespace and Workgroup

1. In the top search bar, type **Redshift** and click it.
2. In the left sidebar, look for **Redshift Serverless**, or click "Try Redshift Serverless" from the home page.
3. Click **Get started with Redshift Serverless**.
4. Configure:
   - **Namespace name:** `datapipeline-namespace`
   - **Workgroup name:** `datapipeline-workgroup`
   - **Base RPU capacity:** 8 RPUs (minimum and cheapest)
5. Set admin credentials:
   - **Admin user name:** `admin`
   - **Admin user password:** Use the **same password** stored in Secrets Manager (Phase 2)
6. Under "Additional configurations → Network and security", leave all defaults. Redshift Serverless automatically selects your default VPC and subnets.
7. Under "Manage IAM roles", click **Associate IAM role** and select `DataPipeline-RedshiftRole`.
8. Click **Save configuration**, then **Create**.
9. Wait 3–5 minutes until the workgroup status changes from "Creating" to **Available**.
10. Once available, click on `datapipeline-workgroup` and copy the **Endpoint**. It looks like:
    ```
    datapipeline-workgroup.[account-id].[region].redshift-serverless.amazonaws.com:5439
    ```
    Save this — you'll need it for the Glue connection.

> ✅ **Redshift is ready when** the workgroup status shows "Available". Do not proceed until it's green. There's no cluster to "pause" — Redshift Serverless automatically shuts down compute when idle, so you won't be charged when it's not in use.

### Step 6.2 — Create a Redshift Connection in AWS Glue

Once your Redshift Serverless workgroup is **Available**, create a Glue network connection so Glue jobs can reach it inside your VPC.

1. In the top search bar, type **Glue** and click it.
2. In the left sidebar, click **Data connections**, then click **Create connection**.
3. Configure the connection:
   - **Connection type:** Amazon Redshift
   - **Connection name:** `Redshift connection`
   - **Redshift cluster / workgroup:** Select `datapipeline-workgroup` from the dropdown
   - **Database name:** `dev`
   - **Username:** `admin`
   - **Password:** Your Redshift admin password (same as stored in Secrets Manager)
4. Under **Network options**, Glue will automatically detect your VPC, subnet, and security group from the workgroup. Confirm the values shown match your setup.
5. Click **Create connection**.
6. Once created, you will see **Redshift connection** listed under **Current connections** with type **Amazon Redshift** and your VPC/subnet details populated. This confirms Glue can reach Redshift inside your private network.

> ✅ **Checkpoint:** The connection should appear with your VPC ID, subnet ID, and security group. Glue jobs must have this connection attached to run SQL against Redshift Serverless.

---

## Phase 7: Set Up AWS Glue

AWS Glue is a serverless data integration service. It runs your Python scripts to read, parse, and transform your CSV source data — the engine that does the actual processing work.

### Step 7.0 — One-Time Schema Setup in Redshift Query Editor

> ⚠️ **Do this once before creating any Glue jobs.** This step creates the external schema and the `public.reviews` table that all Glue SQL jobs depend on. The Step Functions pipeline does **not** run this automatically.

1. In the top search bar, type **Redshift** and click it.
2. In the left sidebar, click **Query editor v2**.
3. In the editor, connect to your `datapipeline-workgroup` if not already connected.
4. Open a new query tab and copy-paste the full contents of `reviewsschema.sql` from your scripts bucket (`s3://etl-redshift-scriptbucket-mhs/sql/reviewsschema.sql`).
5. Click **Run**. You should see a success message — the external schema pointing to your raw S3 bucket and the `public.reviews` internal table are now created.
6. Confirm by running:
   ```sql
   SELECT COUNT(*) FROM public.reviews;
   ```
   If this returns without error, the schema is ready.

> ✅ **Checkpoint:** Once `public.reviews` exists and is queryable, proceed to create the Glue jobs below. Running `reviewsschema.sql` a second time will cause errors — run it only once.

---

You will create **two Glue jobs** that share the **same script** (`rs_query.py`) but are configured with **different `--file` parameters** to run different SQL files:

| Job Name | SQL File | Purpose |
|----------|----------|---------|
| `DataPipeline-ETL-Job2` | `sql/etl.sql` | Loads and transforms raw reviews data into Redshift |
| `DataPipeline-ETL-Job3` | `sql/topreviews.sql` | Exports top reviews results to S3 processed bucket |

---

### The Shared Script (`rs_query.py`)

Both jobs use the same script, uploaded to `s3://etl-redshift-scriptbucket-mhs/python/rs_query.py`. The script uses a state-machine SQL parser that correctly handles semicolons inside comments and strings, and connects to Redshift using `pgdb`.

```python
# rs_query.py — Python Shell, Python 3.6 Glue — FINAL VERSION
#
# FIX: replaced naive raw_sql.split(';') with a proper state-machine splitter.
# The state machine tracks three states:
#   NORMAL       — semicolons here are real statement terminators
#   LINE_COMMENT — text after -- until newline; semicolons are ignored
#   STRING       — text inside '...'; semicolons are ignored; '' = escaped quote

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

        # LINE COMMENT: consume from -- to end of line
        if ch == '-' and i + 1 < n and sql[i + 1] == '-':
            j = i
            while j < n and sql[j] != '\n':
                j += 1
            current.append(sql[i:j])
            i = j
            continue

        # SINGLE-QUOTED STRING: consume '...' honouring '' escape
        if ch == "'":
            j = i + 1
            while j < n:
                if sql[j] == "'" and j + 1 < n and sql[j + 1] == "'":
                    j += 2
                elif sql[j] == "'":
                    j += 1
                    break
                else:
                    j += 1
            current.append(sql[i:j])
            i = j
            continue

        # STATEMENT TERMINATOR (only reached in NORMAL state)
        if ch == ';':
            stmt = ''.join(current).strip()
            if stmt:
                statements.append(stmt)
            current = []
            i += 1
            continue

        current.append(ch)
        i += 1

    stmt = ''.join(current).strip()
    if stmt:
        statements.append(stmt)

    return statements


# 1. Get job arguments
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

# 2. Fetch credentials from Secrets Manager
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

# 3. Read SQL file from S3
print("[INFO] Reading SQL from s3://{}/{}...".format(bucket, sql_file))
try:
    s3      = boto3.client('s3')
    obj     = s3.get_object(Bucket=bucket, Key=sql_file)
    raw_sql = obj['Body'].read().decode('utf-8')
    print("[INFO] SQL file read ({} characters).".format(len(raw_sql)))
except Exception as e:
    print("[ERROR] Failed to read s3://{}/{}: {}".format(bucket, sql_file, e))
    raise

# 4. Parse SQL statements with the state-machine splitter
sql_statements = split_sql_statements(raw_sql)
print("[INFO] Found {} SQL statement(s) to execute.".format(len(sql_statements)))

# 5. Connect using pgdb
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

# 6. Execute each SQL statement
cursor  = con.cursor()
results = []

for i, sql in enumerate(sql_statements, start=1):
    full_sql = sql + ';'
    print("[INFO] Executing statement {}/{}...".format(i, len(sql_statements)))
    print("[DEBUG] SQL preview: {}...".format(full_sql[:120].replace('\n', ' ')))
    try:
        cursor.execute(full_sql)
        con.commit()
        try:
            rows = cursor.fetchall()
            print("[INFO] Statement {} done — {} row(s) returned.".format(i, len(rows)))
            results.append(rows)
        except Exception:
            print("[INFO] Statement {} done — no result set (DML/DDL).".format(i))
            results.append(None)
    except Exception as e:
        print("[ERROR] Statement {} failed: {}".format(i, e))
        con.rollback()
        cursor.close()
        con.close()
        raise

# 7. Clean up
cursor.close()
con.close()
print("[INFO] Connection closed.")
print("[INFO] All {} statement(s) executed successfully.".format(len(sql_statements)))
print("[INFO] Results: {}".format(results))
```

---

### Step 7.1 — Create Job 1: `DataPipeline-ETL-Job2` (ETL Load)

1. In the top search bar, type **Glue** and click it.
2. In the left sidebar, click **ETL jobs → Jobs**, then **Create job**.
3. Select **Script editor**, Engine: **Python Shell**, Options: **Upload a script**, and upload `rs_query.py` from your scripts bucket — or paste the script above directly.
4. Change the job name to: `DataPipeline-ETL-Job2`
5. Click the **Job details** tab and configure:
   - **Job type:** Python Shell
   - **IAM Role:** `DataPipeline-GlueRole`
   - **Glue version:** Glue 1.0 (Python 3.6) — required for `pgdb`
   - **Max capacity:** 0.0625 DPU
   - **Script path:** `s3://etl-redshift-scriptbucket-mhs/python/rs_query.py`
   - **Connections:** Select `Redshift connection` (created in Phase 5)
6. Scroll down to **Job parameters** and add the following (each key must start with `--`):

   | Key | Value |
   |-----|-------|
   | `--JOB_NAME` | `DataPipeline-ETL-Job2` |
   | `--db_host` | Your Redshift Serverless endpoint (e.g. `default-workgroup.9142167843...`) |
   | `--db_name` | `dev` |
   | `--db_port` | `5439` |
   | `--secret_name` | `datapipeline/redshift/credentials` |
   | `--bucket` | `etl-redshift-scriptbucket-mhs` |
   | `--file` | `sql/etl.sql` |

7. Click **Save**.

> ✅ **Test:** Click **Run**. In the "Runs" tab, status should go from "Running" to "Succeeded" in 2–3 minutes. If it fails, click the run → **Output logs** to debug.

---

### Step 7.2 — Create Job 2: `DataPipeline-ETL-Job3` (Top Reviews Export)

1. Repeat the same process as Step 6.1 — create a new job with the **same script** (`rs_query.py`).
2. Change the job name to: `DataPipeline-ETL-Job3`
3. Apply the **same Job details settings** (Job type, IAM Role, Glue version, Max capacity, Script path, Connections).
4. In **Job parameters**, use these values — note only `--JOB_NAME` and `--file` differ from Job2:

   | Key | Value |
   |-----|-------|
   | `--JOB_NAME` | `DataPipeline-ETL-Job3` |
   | `--db_host` | Your Redshift Serverless endpoint (same as Job2) |
   | `--db_name` | `dev` |
   | `--db_port` | `5439` |
   | `--secret_name` | `datapipeline/redshift/credentials` |
   | `--bucket` | `etl-redshift-scriptbucket-mhs` |
   | `--file` | `sql/topreviews.sql` |

5. Click **Save**.

> ✅ **Test:** Click **Run** on Job3. It should also complete with status "Succeeded".

---

## Phase 8: Create the Step Functions State Machine

Step Functions is the brain of your pipeline — it orchestrates everything: starting Glue jobs, waiting for results, and sending SNS alerts on failure.

1. In the top search bar, type **Step Functions** and click it.
2. Click **Create state machine**.
3. Select **Write your workflow in code**, Type: **Standard**, click **Next**.
4. Delete any existing code and paste the following JSON:

```json
{
  "Comment": "Data Pipeline Orchestrator — ETL load then TopReviews export",
  "StartAt": "ReadFilterJob",
  "States": {

    "ReadFilterJob": {
      "Type": "Task",
      "Resource": "arn:aws:states:::glue:startJobRun.sync",
      "Parameters": {
        "JobName": "DataPipeline-ETL-Job2",
        "Arguments": {
          "--db_host":     "default-workgroup.914216784354.us-east-1.redshift-serverless.amazonaws.com",
          "--db_name":     "dev",
          "--db_port":     "5439",
          "--secret_name": "datapipeline/redshift/credentialsss",
          "--bucket":      "etl-redshift-scriptbucket-mhs",
          "--file":        "sql/etl.sql"
        }
      },
      "Next": "ReportJob",
      "Catch": [
        {
          "ErrorEquals": ["States.TaskFailed"],
          "Next": "NotifyFailure",
          "ResultPath": "$.cause"
        }
      ]
    },

    "ReportJob": {
      "Type": "Task",
      "Resource": "arn:aws:states:::glue:startJobRun.sync",
      "Parameters": {
        "JobName": "DataPipeline-ETL-Job3",
        "Arguments": {
          "--db_host":     "default-workgroup.914216784354.us-east-1.redshift-serverless.amazonaws.com",
          "--db_name":     "dev",
          "--db_port":     "5439",
          "--secret_name": "datapipeline/redshift/credentialsss",
          "--bucket":      "etl-redshift-scriptbucket-mhs",
          "--file":        "sql/topreviews.sql"
        }
      },
      "End": true,
      "Catch": [
        {
          "ErrorEquals": ["States.TaskFailed"],
          "Next": "NotifyFailure",
          "ResultPath": "$.cause"
        }
      ]
    },

    "NotifyFailure": {
      "Type": "Task",
      "Resource": "arn:aws:states:::sns:publish",
      "Parameters": {
        "TopicArn": "arn:aws:sns:us-east-1:914216784354:redshift-sns-topic",
        "Message.$": "$.cause"
      },
      "End": true
    }

  }
}
```

5. Click **Next** and configure:
   - **Name:** `DataPipeline-Orchestrator`
   - **Permissions:** Choose an existing role → `DataPipeline-StepFunctionsRole`
6. Click **Create state machine**.
7. Click **Start execution**, leave input as `{}`, and click **Start execution**.

> ✅ Watch the visual flow animate. Green = success, red = failure. The Glue job should complete successfully.

---

## Phase 9: Set Up AWS QuickSight for Visualization

QuickSight is your business intelligence tool — end users log in here to see charts and dashboards built from your processed data.

### Sign Up

1. In the top search bar, type **QuickSight** and click it.
2. If first time, click **Sign up for QuickSight**.
   - Edition: **Enterprise**
   - Authentication: IAM federated identities and QuickSight-managed users
   - Account name: `datapipeline-account`
   - Under "QuickSight access to AWS services", check **Amazon S3** and select both your raw and processed buckets.
3. Click **Finish**.

### Create a Data Source

1. Click **Datasets** in the left sidebar, then **New dataset → S3**.
2. Data source name: `ProcessedDataSource`
3. Create a `manifest.json` file with:
   ```json
   {
     "fileLocations": [{
       "URIPrefixes": ["s3://datapipeline-processed-[your-name]/output/"]
     }],
     "globalUploadSettings": {
       "format": "CSV",
       "delimiter": ",",
       "containsHeader": "true"
     }
   }
   ```
4. Upload `manifest.json` to your scripts S3 bucket, copy the S3 URL, and paste it into the manifest file URL field.
5. Click **Connect**.

### Create a Dashboard

1. Click **Visualize** after connecting the dataset.
2. Drag fields from the Fields panel to the canvas. QuickSight will suggest chart types.
3. Click **Publish dashboard**, name it `DataPipeline-Dashboard`, and click **Publish dashboard**.

---

## Phase 10: End-to-End Testing

| Test | What to Check |
|------|---------------|
| **Test 1** | Go to Step Functions, click your state machine, click **Start execution**. Every step should turn green. |
| **Test 2** | Go to Glue > Jobs. Check both `DataPipeline-ETL-Job2` and `DataPipeline-ETL-Job3` in the Runs tab. Both should show status "Succeeded". |
| **Test 3** | Check your `datapipeline-processed` S3 bucket for new output files in the `output/` folder. |
| **Test 4** | Simulate failure: add a syntax error to your Glue script, re-run the state machine, and confirm you receive an SNS email alert. |
| **Test 5** | Refresh your QuickSight dataset — the dashboard should update with new data. |

---

## Troubleshooting

| Problem | Solution |
|---------|----------|
| **Glue job fails with "Access Denied"** | Go to IAM, find `DataPipeline-GlueRole`, verify `AmazonS3FullAccess` is attached. Also confirm bucket names in your script match your actual bucket names exactly. |
| **Redshift Serverless stuck in "Creating" for 10+ minutes** | Refresh the page. If stuck after 15 min, delete the workgroup and namespace and recreate from scratch. |
| **SNS email not arriving** | Check spam. Verify in the SNS console that subscription status is "Confirmed" (not "PendingConfirmation"). |
| **Step Functions fails immediately** | Verify `DataPipeline-StepFunctionsRole` has `AWSGlueConsoleFullAccess` attached. |
| **QuickSight can't connect to S3** | In QuickSight, go to Manage QuickSight > Security & permissions and ensure both S3 buckets are checked. |
| **"Bucket already exists" error** | S3 names are globally unique. Add more random characters or your full name to make yours unique. |

---

## Estimated AWS Costs

> ⚠️ AWS charges for services while they're running. Redshift Serverless automatically pauses compute when idle — you're not charged when it's not in use. Consider setting up **AWS Budgets** to alert you if spending exceeds $10/month.

| AWS Service | Approximate Cost |
|-------------|-----------------|
| S3 Storage (first 5 GB) | Free (free tier) |
| Glue Job (first 1M DPU-seconds/month) | Free tier, then $0.44/DPU-hour |
| Step Functions (first 4,000 transitions/month) | Free (free tier) |
| SNS (first 1M notifications/month) | Free (free tier) |
| Redshift Serverless (8 RPU) | ~$0.36/RPU-hour — only charged when actively running queries |
| QuickSight (1 author) | ~$18/month per author |
| Secrets Manager | ~$0.40/secret/month |

---

## Next Steps

- **Schedule your pipeline:** Add an EventBridge trigger in Step Functions to run the pipeline automatically (e.g., every night at midnight).
- **Load into Redshift:** Update the Glue script to load cleaned data directly into a Redshift Serverless table via JDBC for SQL-based analysis.
- **Add more Glue jobs:** Chain multiple jobs in Step Functions for multi-stage processing.
- **Set up CloudWatch monitoring:** Create dashboards to monitor pipeline health, job durations, and error rates.
- **Learn Redshift SQL:** Use Redshift Query Editor v2 to write queries and analyze your data.
- **Explore Redshift Spectrum:** Query your S3 processed data directly from Redshift without loading it first.
- **Enable Glue Data Catalog:** Automatically catalogue datasets so QuickSight and Redshift can discover them easily.

---

## Resources

- [AWS Documentation](https://docs.aws.amazon.com)
- [AWS Free Training](https://aws.amazon.com/training/digital/)
- Stack Overflow — tag questions with `[aws-glue]`, `[amazon-redshift]`, or `[aws-step-functions]`

---

