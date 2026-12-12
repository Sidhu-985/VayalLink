# Hosting VayalLink on Google Cloud Run

One Cloud Run service gives you two things:

1. **A live link** – the full web app and API at `https://vayallink-….run.app`.
2. **Voice and AI for keyless copies** – anyone who runs `docker compose up`
   without keys (the judges) has their local backend borrow Google speech and
   Gemini from this service through `CLOUD_AI_URL`. Bookings stay on their
   machine. If this service is down, their app falls back to the browser's
   voice and the built-in rule engine, so it never breaks.

No key file is uploaded: on Cloud Run the service uses its own Google identity
for Speech-to-Text / Text-to-Speech (`GOOGLE_SPEECH_ADC=1`). The Gemini key is
set as an environment variable on the service, typed only in your terminal.

## One-time setup (Windows PowerShell)

1. Install the Google Cloud CLI: https://cloud.google.com/sdk/docs/install
   (Windows installer), then open a **new** PowerShell window.
2. Sign in and pick the project that has the speech APIs enabled:

   ```powershell
   gcloud auth login
   gcloud projects list
   gcloud config set project YOUR_PROJECT_ID
   ```

3. Turn on the services Cloud Run needs:

   ```powershell
   gcloud services enable run.googleapis.com cloudbuild.googleapis.com artifactregistry.googleapis.com speech.googleapis.com texttospeech.googleapis.com
   ```

4. **Set a budget alert** so a public link can never surprise you:
   Google Cloud console → Billing → Budgets & alerts → Create budget
   (for example ₹500, alerts at 50 % / 90 % / 100 %).

## Deploy

From the project root (the folder with `Dockerfile` and `docker-compose.yml`):

```powershell
gcloud run deploy vayallink --source . --region asia-south1 --allow-unauthenticated --max-instances 1 --memory 1Gi --timeout 120 --set-env-vars "STT_PROVIDER=google,TTS_PROVIDER=google,GOOGLE_SPEECH_ADC=1,RATE_LIMIT_PER_MIN=300,RATE_LIMIT_PER_DAY=20000,AUTO_CONFIRM_BOOKINGS=0"
```

- Answer **Y** if it offers to create an Artifact Registry repository.
- The first build takes about 10–15 minutes (it compiles the Flutter web app).
- At the end it prints the **Service URL**. That is your live link.

Then add the Gemini key (use a **new** key from https://aistudio.google.com;
type it only here, never in a file in the repo):

```powershell
gcloud run services update vayallink --region asia-south1 --update-env-vars GOOGLE_GEMINI_API_KEY=PASTE_YOUR_NEW_KEY
```

## Redeploy after code changes

Run this from the same folder. It keeps every setting already on the service,
including the Gemini key:

```powershell
gcloud run deploy vayallink --source . --region asia-south1
```

Do **not** repeat the first deploy command with `--set-env-vars`: that flag
replaces all settings and deletes the Gemini key (the app then falls back to
the simpler rule engine).

## Check it

Open `https://YOUR-SERVICE-URL/api/capabilities`. You want:

```json
{"stt":{"available":true,"provider":"google"},"tts":{"available":true,"provider":"google"},"intent_engine":"gemini", ...}
```

Then open the Service URL itself and try the mic in Chrome.

## Point the Docker setup at it

In `docker-compose.yml`, set the default of `CLOUD_AI_URL` to your Service URL:

```yaml
      CLOUD_AI_URL: ${CLOUD_AI_URL:-https://YOUR-SERVICE-URL}
```

Commit and push. Now `docker compose up --build` on any machine gets Google
voice with no keys. `http://localhost:8000/api/capabilities` shows
`"provider": "cloud"` when it is working.

## Notes

- **Limits:** each address may make 30 voice/AI calls a minute and 500 a day
  (`RATE_LIMIT_PER_MIN`, `RATE_LIMIT_PER_DAY`); recordings over ~60 s and
  replies over 1000 characters are refused.
- **Cold start:** with no traffic the service sleeps; the first request then
  takes a few seconds. While judging is on you can keep one instance warm
  (small hourly cost):
  `gcloud run services update vayallink --region asia-south1 --min-instances 1`
  and set it back to `0` afterwards.
- **Data:** the hosted demo uses SQLite inside the container. It resets when
  the service restarts or redeploys, and starts again with the demo owners.
- **Update after code changes:** run the same `gcloud run deploy` command.
- **Turn it off:** `gcloud run services delete vayallink --region asia-south1`.
