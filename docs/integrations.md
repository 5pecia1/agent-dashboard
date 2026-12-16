# Usage integrations

Agent Dashboard includes TeamClaude and Devin usage integrations. Distribution files contain no account credentials; each user connects their own services in Settings. An unconfigured integration makes no requests.

1. Open **Settings** and expand TeamClaude or Devin.
2. Enter and save your service URL and API key. TeamClaude accepts a server root URL or a `/teamclaude/dashboard` URL and an API key. Devin accepts your API server URL and key.
3. Check the usage values and last fetch time in the home screen's usage panels. The same usage information is available in the macOS tray.
4. To disconnect, clear that integration's settings. Your dashboard server, session, and notification settings remain unchanged.

Grok usage is available in the macOS app. Sign in with Grok CLI on that Mac, then open **Settings**, expand **Grok**, and turn usage on. The app reads the Grok CLI login and requests the usage figure itself. It does not store the login token. The web app does not call the usage endpoint. The endpoint is the one the Grok CLI uses and is not a public API, so a CLI change can require an integration update.

Grok Bot weekly usage is a separate switch in that same section. Sign in with Grok Bot on that Mac before enabling it. The macOS app reads that login and requests the usage figure itself. It does not store the login token. The web app does not call that endpoint. The endpoint is the one the Grok Bot app uses and is not a public API, so an app update can require an integration update.

## Ollama Cloud on macOS

Create an API key from your Ollama account, then add it in **Settings → Ollama Cloud**. The app stores the key in your Mac's Keychain and reads the [Ollama Balance API](https://docs.ollama.com/api/balance) directly. Use the same settings section to replace the key or disconnect.

The home card shows your remaining included credits, monthly allowance, purchased balance, and the next included-credit reset. On legacy plans it shows the remaining percentage and reset for each session and weekly limit. The macOS menu bar shows a summary. For subscription billing and individual purchased-credit expiration dates, open your [Ollama account settings](https://ollama.com/settings).

## Account period dates

When the existing usage response supplies a valid plan boundary, the home screen shows **Plan period ends** for Devin. This date is separate from usage resets and is displayed in your device's local time. Missing dates, invalid calendar dates, and timestamps without a timezone are hidden. A failed refresh keeps the last successful date with the panel's stale-reading indicator; disconnecting clears it.

A plan end does not confirm automatic renewal or a scheduled payment. Past dates remain as reported. Usage panels show only the time remaining until reset. Grok CLI's `billingPeriodEnd` describes a weekly credit or calendar-month spending period, so the app does not display it as a subscription billing date. Grok Bot, Claude, and Codex also report usage resets through the current integrations; subscription renewal dates are not available through these integrations.

## Connection and credentials

The web app requires HTTPS service URLs, and each integration server must allow the web app's origin through CORS. A public HTTPS page may be unable to call an HTTP address on a private network directly. In that case, use the macOS app or configure an HTTPS relay that you operate. The dashboard server does not store integration keys on your behalf or automatically proxy requests.

Keys are stored in the current device's app settings or the browser's localStorage. Do not include keys entered in Settings or real account responses in issues or screenshots. Devin usage relies on a CLI-compatible query endpoint separate from the official public API, so provider changes may require integration updates. Devin session-status hook support is independent of usage queries.
