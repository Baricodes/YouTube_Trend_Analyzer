# Weekly seed workflow

1. **Seed storage** – The existing `aws_s3_bucket.raw_content` bucket now hosts a JSON seed (`aws_s3_bucket_object.weekly_seed`) whose key is controlled by `var.weekly_seed_key` and whose contents match `weekly_seed.example.json`. Replace the contents of that file (or switch to a different key) to rotate the weekly niche/max payload.

2. **Step Functions integration** – A new `LoadSeed` task at the beginning of the orchestrator uses the Step Functions AWS SDK integration to call `s3:GetObject`, base64-decode the result, and parse the JSON. The parsed values drive the rest of the workflow so that `ScrapeStep`, `GenerationStep`, and `EmailStep` always consume the latest seed.

3. **Scheduling** – `aws_cloudwatch_event_rule.weekly_seed_scheduler` runs at `var.weekly_seed_schedule_cron` (defaults to Mondays at 12:00 UTC). It passes `seed_key` (and `week_id` for bookkeeping) to `StartExecution` through the event target, so the state machine automatically reloads whatever is stored at that key.

4. **Rotating seeds** – Update the JSON in `weekly_seed.example.json` and apply Terraform to rewrite the bucket object, or upload a new file and point `var.weekly_seed_key` at it. You can keep the same key and overwrite the file each week, or create a new key (e.g., `weekly-seeds/2025-W49.json`) and update the variable/target input accordingly.

