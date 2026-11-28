# Nabeeh API v3 + sequence model (watch recordings): deploy notes

This copy is identical to `nabeeh_api_v3_watch` except that the knock-vs-na sequence model is **ON** by default.

Same API as `nabeeh_api_v2_test` (same endpoints, same responses), with three changes:

| | v2-test | v3 |
|---|---|---|
| Model | `event_classifier_v2.keras` | `event_classifier_v3_watch.keras`, final version: trained on all public data + all T-Watch recordings (17 epochs, same settings as the tested Model B) |
| Too-quiet chunks (RMS < 0.003) | boosted to -20 LUFS and classified | returned as `na` ("too quiet"), same as in training |
| knock-vs-na sequence model | on | **on** (this copy) |

Both changes can be undone without editing code, through environment variables at deploy time:
- `MIN_RMS=0` turns the too-quiet check off
- `USE_TEMPORAL_MODEL=0` turns the sequence model off
- `MODEL_FILE` / `METADATA_FILE` load other model files from `artifacts/`

## Deploy (Windows PowerShell)

```powershell
cd api
gcloud config set project PROJECT_ID
gcloud run deploy nabeeh-api-v3-watch-seq --source . --region us-central1 --memory 2Gi --cpu 2 --timeout 300 --allow-unauthenticated
```

Example with the old behaviour switched back on:

```powershell
gcloud run deploy nabeeh-api-v3-watch-seq --source . --region us-central1 --memory 2Gi --cpu 2 --timeout 300 --allow-unauthenticated --set-env-vars MIN_RMS=0
```

## Check it

Open the service URL in a browser. The JSON should show
`"model": "Nabeeh Event Classifier (event_classifier_v3_watch.keras)"`, `"min_rms": 0.003`, `"temporal_model": true`.

## Point the app at it

`lib/services/event_classifier_service.dart`, set `_baseUrl` to the new service URL (no trailing slash), then rebuild the app.
