# AskSpectra

This standalone Swift package supplies the optional Ask Spectra interface for [Mac](../../wthz-spectra/README.md#ask-spectra-in-the-main-app) and [iPhone](../../wthz-spectra-ios/README.md#ask-spectra).
The astronomy library and widgets have no dependency on it.

## Setup and conversations

`AskSpectraView` hosts an opt-in Settings form.
The scripted provider plays a fixed sample locally.
The OpenAI client supports general questions using the [Responses API](https://developers.openai.com/api/docs/guides/streaming-responses) and explicit [model discovery](https://developers.openai.com/api/reference/resources/models/methods/list/).
The Keychain item is separate from user preferences, bound to the fixed OpenAI endpoint and isolated from Station credentials.
Requests go directly to OpenAI, reject redirects and ask the provider to disable response storage.
[Provider retention rules](https://developers.openai.com/api/docs/guides/your-data) still apply.

Each live question sends the [specialist prompt](Sources/AskSpectra/Resources/Specialist.txt), platform and app version, style preferences, any personal instructions and the question.
The Settings test question remains separate from observing conversations.
On observing screens, `AskBar` and `AskPanel` share one `AskHub` across the app.
Selecting a suggestion only fills the editable draft.
The observer can check the destination and expand the previous exchanges in **Review context** before sending.
The host supplies an allowlist of measurements, optional sensitive items and separate local labels and association identifiers.
Review context shows the selected data, previous exchanges and a bounded local extract of earlier discussion.
Only the approved context goes into the question.
This build cannot execute observing tools.

Saved conversations and a separate recent-activity file live in Application Support on this device.
Activity expires after at most 30 days or 100 entries.
Temporary conversations stay in memory and do not add activities.
The star below a saved response adds it to **Conversation history → Favourites** on that device.
The archive stores the time of the mark with the response, so removing or expiring a conversation also removes its favourites.
Opening a favourite leaves the active conversation and draft intact.
The observer can export saved conversations, including their shared context, as Markdown or PDF.
The bundled [drift scan article](Sources/AskSpectra/Resources/DriftScan.md) is a starting point for the later Guide.
Capability checks use synthetic inputs only and require confirmation before any billable requests.
Reported monthly tokens stay on the device.
Optional cost estimates use the observer’s GBP rates for the selected model.

### Reasoning and answer length

The [model profiles](Sources/AskSpectra/Reasoning.swift) list supported [OpenAI reasoning efforts](https://developers.openai.com/api/docs/guides/reasoning).
Keep the list specific to documented model identifiers and their dated snapshots.
Unknown models omit the reasoning field and use the provider default.
The picker remembers each model’s last choice on this device.

The Responses API counts reasoning and visible text against one output ceiling.
Short, Standard and Detailed start at 1,024, 2,048 and 4,096 tokens respectively.
Spectra adds an allowance for the selected effort, from 1,024 tokens for Minimal to 32,768 for Max.
For Astra at Medium, the extra 8,192 tokens give Standard a combined ceiling of 10,240.
These are ceilings, not guaranteed allocations or predicted charges.
Connection checks use the chosen effort with a smaller ceiling of 4,096 tokens per request when reasoning is enabled and 512 otherwise.
If a response reaches its limit, keep any partial text, count reported usage and let the observer decide whether to retry.

## Checks

From this directory run the package tests with or without the optional native Mac screenshots.

```sh
swift test
SPECTRA_RENDER="$(mktemp -d)" swift test
```

The test suite uses scripted answers and a local URL protocol fixture.
It needs no API key or model account.
The [implementation plan](../../wthz-spectra/docs/ask-spectra-implementation-plan.md) describes the platform integration and [evaluation plan](../../wthz-spectra/docs/ask-spectra-evaluation.md) covers separate live checks.
