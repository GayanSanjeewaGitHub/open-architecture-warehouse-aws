Let me break both of these down with plain analogies.

1. The replication slot filling up the disk
Think of WAL like a "diary" Postgres writes every change to. Normally, once every reader has read a diary page, Postgres shreds it to free up space.

A replication slot is Postgres's promise to a specific reader (your CDC tool): "I will keep every diary page you haven't read yet, no matter how many pile up." That's the whole point of CDC — it needs to replay every change in order, so Postgres can't shred a page the slot hasn't confirmed reading.

Now suppose that reader (your Glue/DMS CDC job) crashes, or you pause it, or it just can't keep up — but you never formally tell Postgres "cancel that promise" (drop the slot). Postgres has no way to know the reader is dead. It just keeps thinking: "they'll come back for these pages eventually," and keeps piling up diary pages forever. Since the database is still getting normal writes the whole time, that pile of un-shreddable diary pages (WAL) grows until it eats all the disk — and when Postgres disk fills up, the whole database can go down, not just the pipeline.

The fix, in plain terms:

Put a smoke alarm on disk usage (CloudWatch alarm) so you notice at 70% full, not 100%.
Tell Postgres "never promise more than X GB of diary pages to any one reader" (max_slot_wal_keep_size) — so a dead reader's slot gets forcibly broken instead of growing unboundedly.
When you actually decommission a CDC job, explicitly cancel the promise (pg_drop_replication_slot) instead of just stopping the consumer process and walking away.
2. The long-running extraction transaction blocking cleanup
Think of VACUUM as a janitor who cleans up "old, no-longer-needed" rows (e.g., a row that was updated 5 times — Postgres keeps old versions around briefly for consistency, then the janitor removes the stale ones).

The janitor's rule is: "I will never throw away a row-version if there's any still-open transaction that started before it was made stale — because that old transaction might still need to see the old version." That's what xmin (the transaction ID watermark) tracks — it's the janitor's cutoff line: "don't touch anything newer than the oldest still-running transaction."

Now your Glue job opens a transaction to read a huge table, and that read takes 40 minutes. For those 40 minutes, Postgres considers that transaction "still open." Every other transaction on the entire database (not just the table you're reading) that creates stale row-versions during those 40 minutes — the janitor isn't allowed to clean any of it up, because technically your long-running read is still "old enough" that it might (in theory) look at those rows.

The practical effect: your read-only extraction job, just by sitting open for a long time, freezes garbage collection for the whole database. Dead rows pile up everywhere (table "bloat"), tables grow much larger than they should, and other transactions trying to update/lock those same rows can get stuck waiting.

The fix, in plain terms:

REPEATABLE READ, kept short: this gives your extraction a single consistent snapshot of the data (so it won't see half-updated data mid-read — same experience Glue wants), but the actual transaction is kept brief, so it stops pinning the janitor's cutoff line for long.
Read from a replica instead of the primary: then your long read's "xmin pin" only affects the replica, not the live OLTP database everyone else is using.
Chunk the extract into many small transactions instead of one giant one, so nothing is "open" for more than a few seconds at a time.
The common thread between both issues: Postgres (and most databases) has to keep extra bookkeeping around specifically because a slow/long-lived consumer is attached — and if that bookkeeping promise isn't bounded or cleaned up properly, it silently grows until something breaks (disk fills, or garbage piles up). Both fixes are really the same idea: give the slow consumer a leash — either a size cap, a time cap, or point it at a replica so its leash doesn't reach the system everyone else depends on.





It maps your exact pipeline — AS400/Postgres/Slack → Glue/Python pulls + Firehose streaming → S3 landing/events → SQS → EMR → Bronze Parquet (domain/region/day partitioned) → dbt → Silver/Gold → downstream RDS/DB2 — into 9 stages with 41 documented failure modes, each written as: scenario, root cause, the real-world case it's cited from, and the fix teams actually shipped. A clickable schematic at the top jumps to each stage.

Highlights worth flagging directly:

AS400: CCSID-65535 columns silently return EBCDIC/binary instead of text unless you force translate binary=true; there's no native CDC, so most shops fall back to full snapshots or watermark pulls.
Firehose: the small-files problem is structural at low throughput (buffer interval always fires before size), and there's a loosely-documented ~500–1000 partition-key ceiling that broke at least one production analytics pipeline.
S3 events → SQS → EMR: S3 notifications are "probably once" by AWS's own admission — build idempotent processing and don't trust them as inventory. Long EMR jobs can get dead-lettered purely from visibility-timeout churn, not actual failure.
Bronze: small-file query overhead is dominated by per-file metadata parsing (~200ms/file) independent of data size — compaction (Iceberg/Hudi) is the real fix, not just bigger buffers.
dbt: the default merge incremental strategy falls over past ~100M rows; partition-scoped insert_overwrite is what actually works at that scale.
Ops: nobody can answer "what does this one table cost" because Glue/Firehose/EMR/Athena bill independently with no cross-service attribution — tagged workgroups + CUR joins is the documented workaround.