# VeneraX Guide

🛑 **VeneraX currently has no official website**

Beware of fake sites. **Only official source:** [Releases](https://github.com/Kyosee/VeneraX/releases)

This document covers the setup steps and controls for each feature. If a setting is hard to find, use the search box at the top of the settings page.

## Contents

- [Finding settings](#finding-settings)
- [Update detection method](#update-detection-method)
- [AI Translation](#ai-translation)
  - [Setup](#setup)
  - [Target languages](#target-languages)
  - [Source languages and recognition models](#source-languages-and-recognition-models)
  - [Custom translation scripts](#custom-translation-scripts)
  - [Enabling](#enabling)
  - [Controls while reading](#controls-while-reading)
  - [Adjusting results](#adjusting-results)
  - [Performance and usage](#performance-and-usage)
  - [Things to know](#things-to-know)
- [Import local comics](#import-local-comics)
- [Portable mode on Windows](#portable-mode-on-windows)
- [Comic cache directory](#comic-cache-directory)
- [Favorite folders](#favorite-folders)
- [Collections](#collections)
  - [Creating](#creating)
  - [Chapter layout](#chapter-layout)
  - [Editing](#editing)
  - [Limitations](#limitations)
- [Auto page turning](#auto-page-turning)
- [E-ink screens](#e-ink-screens)
- [Non-obvious controls](#non-obvious-controls)

## Finding settings

Open Settings: wide windows show categories on the left and their contents on the right. Phones and narrow windows show a category list; choose a category and use Back to return to the list. Common options appear on the category page, while further options such as page layout and gestures are under "More settings".

| Category | Main options |
| --- | --- |
| Appearance & layout | Theme, language and holiday effects. The "Layout and navigation" group includes Home Page Layout, Image Favorites Tabs, and app icons and predictive back animation on supported platforms |
| Reading settings | Reading mode; "Page layout", "Auto turning & preload", "Gesture settings", "Display settings", "Image processing / enhancement", "Favorites settings" and "E-ink screen" |
| AI Translation | Languages, performance mode, providers, models and prompt; "Advanced translation settings" and "Help & cleanup" |
| Library & favorites | Favorite actions, follow updates, sorting and new favorite position, and invalid favorite cleanup |
| Browsing & filters | Comic list style, card information, search preferences, browsing pages, content blocking and comic sources |
| Downloads & storage | Download threads, concurrent tasks, Wi-Fi-only downloads and cache. Under "Storage locations", choose where to store local comics and cached images or turn on Portable mode on Windows |
| Sync & backup | WebDAV, sync mode and backup retention; "Sync preferences", "Import, export & history" and the WebDAV comic library |
| Network | Proxy and DNS overrides; download options are under "Downloads & storage" |
| Privacy & device | App lock, background behavior, and window, tray and keyboard shortcut options on supported platforms |
| About & help | Check for updates, Changelog and Guide. Under "Diagnostics & debugging" you can view app logs and crash history, export a diagnostic report or open debugging tools |

On the Home card, **Turn off effects for this holiday** hides the current holiday on this device only. December 31 and January 1 count as one New Year celebration. To bring it back during the holiday, turn on **Settings → Appearance & layout → Holiday effects**. If the switch is already on, turn it off and back on. The switch still follows your appearance sync preference.

To hide covers on Home, tap **Edit Home** to the right of the search bar. Turn off **Show thumbnails** under History, Read Later, Translation Library, Local or Collections, then tap **Done**. Each card has its own switch, on by default. You can still tap the heading to open the list or use Reading Statistics on the History card. The eye icon hides the whole card and keeps your thumbnail preference for when you show it again.

Open **Settings → About & help → Version and updates → Changelog** to see what changed in the installed version. Select the version at the top to read notes for earlier stable releases, even offline. The link in the top right opens all releases on GitHub and requires an internet connection.

After a crash, reopen VeneraX and select **View** in the startup notice or open **Settings → About & help → Diagnostics & debugging → Crashes & unexpected exits**. Choose a report by time, review the redacted preview, then copy, save or share it where supported. If the system did not record the exit time, the list shows the last observation. A memory warning is only a clue. To inspect the current session, open **Export diagnostic report** and select **This run**.

While the app is in use, it checks memory, image cache, reading page and task counts every 5 seconds and records changes over the last 60 seconds. Turn on **Detailed diagnostics** before reproducing an issue to sample every second for 10 minutes. The latest 5 reports stay on this device. You can delete one or clear them all. VeneraX does not upload reports automatically or sync them with WebDAV. Check for private details such as book titles in error messages before sharing.

While reading on desktop, press `F8` to turn AI translation on or off for the current comic and compare it with the original. Change or clear the binding in "Privacy & device → Keyboard shortcuts → Toggle AI translation". If you previously assigned `F8` to another action, that binding is preserved; choose another key for translation. When setup is incomplete, enabling translation follows your existing translation-guide preference.

Search by name or keyword at the top of Settings, then select a result to open its category or subpage and locate the option. On desktop, `Ctrl+K` (`Cmd+K` on macOS) focuses search. When an option depends on another switch or reading mode, search explains the dependency and locates the prerequisite without changing your settings. Options unsupported on your platform are hidden.

While reading, open the reader menu → Settings to adjust reading options in the sidebar. Opening an entry under "More settings" or "AI Translation" changes the page inside the sidebar. Back returns one level, or closes the sidebar from its first page. Sidebar search only includes reading and translation settings.

Settings with scope controls inherit in this order: current comic → this device → global. Turn on "Enable comic specific settings" or "Enable device specific settings" to customize that scope; the explanation at the top and labels on individual settings show the current scope. Choose "Use inherited value" on an overridden option to restore its parent value. Device-local options such as cache paths, translation performance and e-ink settings keep their separate scope, as explained on their pages.

Go to **Settings → Browsing & filters → Comic Source**. Paste a URL under **Add comic source** and select the check mark or press Enter. A single source script (`.js`) installs directly. If the URL returns a library catalog such as `index.json`, the app names and saves the library and briefly shows its name. Open **Source Libraries**, select the saved library, then choose **Add** next to each source you want.

If different URLs produce the same library name, the app appends the first available number, as in “Books”, “Books 1” and “Books 2”. Submitting the same URL again keeps the existing name and enabled state.

## Update detection method

Expand a source on the **Comic Source** page and choose **Update detection method**. **By update time** is the default and keeps the existing date comparison. For a source without a reliable update date, select **By new chapters**. The choice is saved per source, and each check uses only that method. There is no automatic mode.

Chapter comparison uses the source's existing catalog; no script change is needed to enable it. The first chapter check or a method change initializes comparison data without raising an update, while keeping existing unread marks. Later, only previously unseen chapter IDs trigger an update; renaming, reordering, or removing and restoring known chapters does not. Chapter IDs must remain stable. A missing catalog, an explicitly incomplete catalog, or duplicate IDs fails the check and preserves previous records, without falling back to dates.

### Hidden comics in Follow Updates

The home badge, the update count in the summary, and the tab counts include only visible comics. A comic in several followed folders counts once. The total number of comics in the summary includes hidden titles. Completion notifications count visible updates found by that check.

Select the hidden count in a tab to see which comics were hidden and which rules matched. **Mark all as read** applies only to visible updates. To show a comic again, edit **Keyword blocking** or **Tag blocking** under **Settings → Browsing & filters → Content filters**. Its unread updates will reappear.

<!--anchor:ai-translation-->
## AI Translation

Recognizes the text on a page and draws the translation onto the image, leaving the artwork intact.

Detection and recognition run on the device; the recognized text is sent to an AI service you configure yourself. The app includes no account and no credits.

<!--anchor:translation-setup-->
### Setup

In **Settings → AI Translation**, choose **Tutorial** to compare the original and translated sample, then set up your translation service and recognition models. If setup is incomplete when you enable translation for a comic, the tutorial opens at the first missing step. Choose **Skip** to turn off automatic prompts on this device. Under **Help & cleanup**, you can reopen **How AI translation works** or turn **Show translation guide automatically** back on.

1. Open **Settings → AI Translation**. Choose the language and performance mode under **Translation preferences**. Configure and test your provider under **Translation services**.
2. "LLM providers" → add one. Select "Google Translate" and save. Each line is translated on its own, so wording and character names may vary between pages, and quality is below an AI model. It is not an official API, so it can be rate-limited or stop working at any time — use an AI model if you need reliability.
3. For better results pick "AI model": enter the API URL and API key (some local services can leave it blank), then tap "Get models" to choose a model. Any OpenAI-compatible service works. If model fetching fails, enter the model name manually. You can add several providers and switch at any time.
4. "Test translation" → a returned translation confirms the configuration works.
5. Open **Model management → Model library**. Under **Text detection**, download the shared default detector, PP-OCRv5 mobile (~4.8 MB). Under **Text recognition**, download the recognizer and dictionary for the comic’s original language. **Optional enhancements** offers speech bubble detection if needed.

| Language | Size |
| --- | --- |
| Japanese (incl. vertical text) | ~460 MB |
| Chinese (Simplified + Traditional) | ~17 MB |
| English | ~9 MB |
| Korean | ~8 MB |

With **Source language** set to **Auto detect**, the app chooses from your installed built-in recognizers. You can install several if you read comics in multiple languages.

After downloading, open **My models** to choose a detector from the dropdown and see your installed recognizers under **Text recognition**. **Dialogue only** can use built-in rules or the optional 11.1 MB RT-DETR download to help distinguish text inside and outside bubbles. Switch it on or off under **My models → Optional enhancements**. Switching it off keeps the file. **All text** skips this enhancement. Default text removal and translated text layout run on your device with no additional model. **Model management** includes the offline [Model sources and licenses](model-notices.en.md).

<!--anchor:translation-target-->
### Target languages

"Target language" includes Simplified Chinese, Traditional Chinese, English, Japanese, Korean, French, German, Spanish, Russian and Vietnamese. You can add a language that is not listed:

1. Settings → AI Translation → "Custom languages" → "+" next to "Target languages".
2. "Language name": the AI model translates into this name. Write it in that language, such as `ไทย` or `Bahasa Indonesia`.
3. "Language code": sent to Google Translate and translation scripts, such as `th`, `id` or `pt-BR`. Use a code your service supports.
4. Save, then select it under "Target language".

- Translated pages are stored by language code, so a code cannot be changed after it is added. The name can be changed at any time.
- Removing a custom language does not delete pages already translated into it; adding the same code again brings them back.
- Built-in languages cannot be removed or changed. The custom list travels with your backups across devices.
- Source languages are extended in the next section.
- Translations are laid out left to right, so right-to-left languages such as Arabic or Hebrew may not display correctly.

<!--anchor:translation-source-->
### Source languages and recognition models

Built-in source languages and the recognition model each uses:

| Source language | Recognition model |
| --- | --- |
| Japanese | Manga OCR (~460 MB) includes an encoder, decoder and vocabulary for horizontal and vertical text |
| Simplified Chinese | PP-OCRv5 mobile with its matching Simplified and Traditional Chinese dictionary |
| Traditional Chinese | Requires PP-OCRv5 mobile with its Simplified and Traditional dictionary (~17 MB) |
| English | PP-OCRv3 English recognizer and English dictionary |
| Korean | Korean mobile v2.0 recognizer and Korean dictionary |

- Simplified and Traditional Chinese share the PP-OCRv5 mobile weights and a dictionary of about 18,000 characters. This recognizer reads horizontal and vertical Chinese.
- "Auto detect" distinguishes Simplified and Traditional Chinese. Once the text is recognized as Chinese, script conversion runs locally. Traditional-to-Simplified conversion uses dedicated character and phrase dictionaries and preserves the source lines where possible, without sending them to the translation service.
- Cross-language translations wrap within independent text blocks. When a detected line has no recognition result or the translated text cannot fit, that region keeps the original text. Decorative lettering may still be misread. Use "Re-translate this page" on older pages to generate the new line information.
- For a Traditional comic, choose "Traditional Chinese" as the source language. Under "Auto detect", vertical Chinese may be read by the Japanese model as Japanese; choosing the language avoids that.
- If previously opened Traditional pages were recorded as having no text to translate, first choose the correct source language and prepare its model, then long-press "Pre-translate" on the details page → "Re-translate" to recognize them again.

**Model size and accuracy**

Check whether the matching dictionary covers the characters in your comic, then compare recognition quality and speed on your device. PaddleOCR cannot output a character outside its dictionary and may skip or misread it. The table shows one desktop comparison using rendered dialogue. The v6 recognizers were included only for this desktop comparison. Lettering and screentone can affect results on real pages.

| Model | Result |
| --- | --- |
| PP-OCRv4 Chinese / Latin (~11 MB, retired, shown for comparison) | ~17% wrong Traditional characters and could not read this sample’s vertical text |
| PP-OCRv5 mobile Chinese (~17 MB) | No errors on the Simplified, Traditional or vertical samples in this test |
| PP-OCRv6 small (~21 MB) | Same as above, slightly slower |
| PP-OCRv6 tiny (~4.5 MB) | About 3x faster, ~18% wrong Traditional characters |

**Adding another source language**

1. Open **Settings → AI Translation → Model management**. The Latin, Cyrillic and Thai recognition presets and the option to add a custom source language are all available here.
2. In **Model library**, open the **Text recognition** tab and choose the script, such as Latin for French or Cyrillic for Russian. Open the model details and tap **Add source language** to enter a name and code, such as `fr`, `ru` or `th`. The **+** menu also lets you add a language.
3. Each preset uses PP-OCRv5 mobile weights and a matching dictionary published by RapidAI/RapidOCR on ModelScope. To use another source, enter the recognition model URL (.onnx) and its matching character dictionary URL (.txt).
4. Presets show an estimated download size. For new links, the app asks the file host for the size. Confirm to download, or use the files already on your device.

- Only PP-OCR text recognition models (CTC) in ONNX format work, together with the character dictionary they were trained with. Paddle, MNN or PyTorch files and encoder-decoder models such as manga-ocr do not.
- "Input height": 48 for PP-OCRv3 and later, 32 for older models.
- After download the model is run once; if it cannot run, is not a recognition model, or its class count does not match the dictionary, the files are deleted and the reason is shown.
- Custom source languages must be selected under "Source language"; "Auto detect" only chooses among the built-in languages.
- The language list travels with your backups; model files do not, so each device downloads its own.

**Custom text detection model**

In **Model library → Text detection**, you can download PaddlePaddle’s PP-OCRv5 mobile (~4.8 MB) or RapidAI’s PP-OCRv6 small (~9.9 MB). After downloading one, choose it under **My models**. All languages share this detector. It returns the location of the text. A separate recognition model reads the text itself.

If you previously downloaded the retired PP-OCRv4 text detector or Chinese / Latin recognizer, open **My models → Older model files** to check the space they use or delete them. Both have been removed from the model library.

<!--anchor:translation-script-->
### Custom translation scripts

Use a script for a translation service whose request format, authentication or response does not match OpenAI, or for your own translation gateway. OpenAI-compatible services can use "AI model" directly and do not need a script. A script replaces only the text translation step; text detection and recognition models are still required.

1. Settings → AI Translation → "LLM providers" → add or edit a provider.
2. Choose "Custom translation script" as the service type. Fill in the API URL, API key and model name as your script requires. These three fields are passed to the script as parameters; unused fields can remain empty.
3. Open "Edit translation script" and define `translate(input)`. Start with the offline example below if needed, then tap "Test script".
4. Tap "Save" at the top of the editor, then also "Save" in the provider dialog, and select that provider in the list. Saving the editor or passing a test does not automatically save and activate the provider.

The function receives an object containing:

| Field | Meaning |
| --- | --- |
| `texts` | An array of input strings, possibly from one or several pages |
| `sourceLang` | Source language code, such as `en`, `ja` or `zh`. `auto` means the app has not determined the language yet; your script or service must detect it, or map it to the API's auto-detection parameter |
| `targetLang` | Target language code, such as `zh`, `zh-TW` or `en`, or the code of a custom target language; map language codes as required by your service |
| `glossary` | Up to 80 terms from this comic's glossary that match the current request's original text, as `{source: translation}`. The same selection rules apply to built-in AI translation. The script must pass them to the service or apply them itself to keep names consistent |
| `provider` | The provider dialog's `{url, key, model}`, all strings. The app does not append URL paths or add authentication headers for your script |

Return `{texts: [...], glossary: {...}}`, with `glossary` optional, or return a plain array of strings. There must be exactly one string per input, in the same order. Glossary keys and values must also be strings; returned terms are used in later translations of the comic. Entries that are too long or resemble sentences, URLs or numbers are filtered out. Return a JavaScript object or array directly, without wrapping the result in `JSON.stringify`.

**Offline smoke test**: this makes no network request and only prefixes each input with `[test]`. It checks script execution and the result format; **it does not translate**. The test should display `[test] Hello`. Replace it before using translation while reading.

```javascript
function translate({texts}) {
    // Smoke test only; no translation or network request.
    return {texts: texts.map(text => '[test] ' + text)};
}
```

**HTTP integration example**: this assumes your service accepts `texts`, `source`, `target`, `model` and `glossary`, and returns `{"translations":[{"text":"你好"}],"glossary":{}}`. It demonstrates request and response mapping, not a ready-to-use universal API. Adapt the fields, authentication and language codes to your service's documentation, and enter the full endpoint in the provider's API URL field.

```javascript
async function translate({texts, sourceLang, targetLang, glossary, provider}) {
    const headers = {'Content-Type': 'application/json'};
    if (provider.key) headers.Authorization = 'Bearer ' + provider.key;
    const response = await Network.sendRequest(
        'POST', provider.url, headers,
        JSON.stringify({
            texts, source: sourceLang, target: targetLang,
            model: provider.model, glossary
        })
    );
    if (response.status < 200 || response.status >= 300) {
        throw new Error('HTTP ' + response.status);
    }
    const data = JSON.parse(response.body);
    // Adapt this mapping to your API's response.
    return {
        texts: data.translations.map(item => item.text),
        glossary: data.glossary || {}
    };
}
```

`Network.sendRequest(method, url, headers, data)` makes an HTTP(S) request and returns `response.status` (status code), `response.headers` (headers with array values) and `response.body` (response text). Serialize JSON request bodies and parse JSON responses yourself. Unsuccessful HTTP status codes do not automatically throw a script error; check them as in the example. Standard JavaScript, `JSON`, array operations and `async` / `await` are available. Network requests are the only supported app API; other Venera APIs, such as file, storage and UI operations, are unavailable.

- "Test script" runs the current editor code with `texts: ['Hello']`, `sourceLang: 'en'`, `targetLang: 'zh'`, an empty glossary and the provider parameters from when you opened the editor. A script with network requests really calls the service and may spend credits. Reopen the editor to test updated provider parameters.
- Tests have a 30-second timeout; normal translation calls have a 3-minute timeout. Each synchronous JavaScript execution has a limit of about 1 second. Avoid infinite loops and long synchronous computations; use asynchronous network requests.
- A missing `translate` function, syntax errors, invalid URLs, failed requests, timeouts, wrong translation counts or types, and malformed glossaries all cause failure. First use the offline example to check execution, then check HTTP status, authentication, language codes and response fields. While reading, tap the failure icon for the error and retry.
- Scripts can read the input text, glossary and provider key, and send requests to HTTP(S) addresses chosen by the script. Run only scripts you understand or trust and check their destinations. Store keys in the provider field and use `provider.key`; do not hardcode them in scripts, examples or error messages.
- Script code stays on this device and does not sync to other devices. Add and test the script separately before using the provider on another device.

<!--anchor:translation-enable-->
### Enabling

Translation is enabled per comic, with no global switch, because it spends your own credits. Two entry points:

- Comic detail page → more menu (top right) → "Enable AI translation".
- Reader → Settings → AI Translation → "Translate pages while reading".

Pages are then translated as they are reached, showing the original until each finishes. To translate in advance, use the "Pre-translate" button on the detail page; work runs in the background and progress appears on the Tasks page.

<!--anchor:translation-reading-->
### Controls while reading

- Image icon in the top bar: switch between the translation and the original for comparison, without changing the translation settings.
- Progress ring in the top bar: this page is being translated.
- Red warning icon in the top bar: this page failed; tap to see why and retry.

<!--anchor:translation-adjust-->
### Adjusting results

Long-press the "Pre-translate" button on the detail page to open:

- **Glossary**: review, correct, import or share names and proper nouns for later translations. Enable AI translation for the comic to use it; running pre-translation first is unnecessary. The public Google Translate service does not use glossaries.
- **Re-translate**: clear translations for the selected languages and text scope, then translate again. The glossary and its sharing links are kept.

Other options:

- To redo one page: long-press the original/translated image toggle in the reader's top bar, or open the top-bar "…" menu, then choose "Re-translate this page". Both original and translated views support this action. If several images share the screen, select the image before confirming the request. Only the selected page is replaced.
- To redo only some chapters: select them in the chapter picker and use "Re-translate selected".
- If the original lettering leaves smudges, open Settings → AI Translation → Advanced translation settings → Text removal. Smart erase uses nearby pixels to restore the background and screentone. Color patch fills the original strokes with a nearby background color.

#### Importing and sharing a glossary

Each independent or shared glossary can store up to **10,000 terms**. The editor shows the current count and limit, supports searches by source term or translation, and loads long lists as you scroll.

Open **Glossary**, tap the import button in the top bar, and choose **From another comic** or **From a file**. The list shows each comic's cover, title, source, identifier, and **AI translation on** or **AI translation off · glossary kept** status. Search by title, source or identifier. A placeholder appears if the cover cannot load.

The import list offers every eligible nonempty glossary; the source comic does not need an active pre-translation task. Terms kept after turning AI translation off or deleting translated pages are still available to import. **Translation Library** shows saved translations for each comic's current source language, target language and text scope, together with comics that have AI translation enabled, grouped into translated and untranslated sections. The two lists can therefore differ.

Expand **How to import** in the import dialog for an explanation of merging, replacement, conflicting translations, independent copies, sharing, and updating a shared glossary from a file. Before importing, check the preview's new, conflicting, removed and total terms, invalid entries, and affected comics. Expand **Terms after import** to scroll through all final terms. Your existing data stays unchanged until you confirm. Saved page translations use the new terms only after retranslation.

If background translation changes a relevant glossary while the import is being confirmed, the import stops and asks you to review the preview again. Check the updated contents and confirm again to avoid overwriting newly learned terms.

| Option | Effect |
| --- | --- |
| Merge terms | Keep existing terms and add new ones. If one source term has different translations, choose **Keep current translations** or **Use imported translations** |
| Replace terms | Replace the destination glossary's terms with the imported terms. The preview counts terms that will be removed |
| Independent copy | Make a separate copy for this comic. Later edits are independent. If the comic already shares a glossary, it leaves that shared glossary |
| Share one glossary | Link this comic to the source comic's glossary. Edits, automatic learning, deletion, blocking and unblocking affect linked comics. This import's merge or replacement can also affect other comics already linked to the source |
| Update shared glossary | When importing a file into an already shared glossary, update the shared contents. Choose **Independent copy** to change only this comic instead |

Sharing requires the same target language and no conflict between explicitly selected source languages. Automatic source-language detection can be paired with an explicit source language. Language information supplied in a file is checked too; incompatible languages prevent updating a shared glossary. An independent copy shows a language warning and can still be imported after you check its translations.

The shared glossary keeps its explicitly selected or detected source language. Until automatic detection identifies a comic's language, its shared terms are not sent to the translation service. Use and learning start once the language is known to match.

If translation languages become incompatible after sharing is established, that comic stops using, learning and manually editing the shared glossary. Restore compatible language settings, or detach the glossary and maintain a separate copy.

The top of a shared glossary lists its comics. **More → Detach shared glossary** keeps a copy of the terms and blocked terms for this comic and leaves the others unchanged. **More → Clear glossary** lists affected comics and asks for confirmation; it removes terms while keeping blocked terms and saved page translations.

Importing or editing terms does not automatically change saved page translations. New translations use the current glossary; retranslate the relevant pages or chapters to update older results. Retranslating the whole comic or deleting its translation results also keeps the glossary.

Each actual AI request, whether for one page or a group of pages, sends only terms matching that request's original text, up to **80 terms**. Longer terms take priority; among terms of the same length, more frequent matches come first. Unmatched terms and matches outside the selection stay saved in full. Custom translation scripts receive the same filtered `glossary`; public Google Translate does not use it.

Matching handles case differences and equivalent Unicode forms such as fullwidth characters (NFKC), and ignores whitespace between Chinese, Japanese or Korean characters. Latin and similar alphabetic text uses word boundaries to avoid matching a short term inside a longer word. Each OCR text block is matched separately; text is not joined across blocks to form a term.

#### External file formats and export

Import UTF-8 `.json`, `.csv`, `.tsv` or `.txt` files, with or without a UTF-8 BOM. The file limit is **2 MiB (2,097,152 bytes)**. Each independent or shared glossary holds at most **10,000 terms**, with at most **16 characters** in each source term and translation. Empty entries, sentence-like text, URLs, control characters and numeric-only source terms are marked invalid and skipped in the preview. If the resulting glossary exceeds 10,000 terms, reduce the entries first; the import does not silently truncate them.

JSON accepts a simple object such as `{"まひろ":"真寻","みはり":"美波里"}`, or the versioned format below with optional language fields. `version` must be the integer `1`, and every key and value in `terms` must be a string. Omit an optional language field entirely when it is unknown.

```json
{
  "version": 1,
  "sourceLang": "ja",
  "targetLang": "zh",
  "terms": {
    "まひろ": "真寻",
    "みはり": "美波里"
  }
}
```

CSV requires the `source,translation` header and exactly two columns per row. Double quotes can wrap fields; write a literal double quote as two double quotes.

```csv
source,translation
まひろ,真寻
みはり,美波里
```

TSV uses the same two header names, separated by a real Tab character. Each pair in this example is separated by a Tab.

```text
source	translation
まひろ	真寻
みはり	美波里
```

TXT has no header. Put one `source=translation` or `source<Tab>translation` pair on each line; `<Tab>` means a real Tab character, not those five characters. Blank lines are ignored. With equals signs, the first equals sign separates the source from its translation.

```text
まひろ = 真寻
みはり = 美波里
```

Identical repeated pairs in a file are deduplicated. If the same source term has different translations within the file, correct the file before importing. Conflicts between the file and your existing glossary follow the choice in the import dialog.

**More → Glossary file formats** provides copyable examples. **More → Export glossary** exports any of these four formats. JSON includes the glossary's translation languages; CSV, TSV and TXT contain terms only, and TXT exports use Tabs. External exports omit blocked terms and sharing links; full backups preserve them.

A translation package for selected comics includes only those comics. Sharing is preserved between selected members of a group when at least two are selected. Selecting just one exports an independent copy, without links to unselected comics.

Older versions still limit each glossary to 80 terms and may truncate larger glossaries restored after a downgrade. Keep a backup from the newer version before downgrading.

<!--anchor:translation-performance-->
### Performance and usage

Each page normally needs one round of OCR and translation. Changing the text removal mode or upgrading the renderer redraws the page from stored translations. If the old 32-group limit skipped text, choose “Re-translate this page” to recognize it and send a new translation request. Settings → AI Translation → Help & cleanup → “Clear translation results” frees storage and keeps each comic's learned language and glossary.

If throughput is poor or the provider returns rate-limit errors, adjust "Performance mode" in Settings → AI Translation. The other options below are under "More settings" → "Advanced translation settings" on that page:

| Setting | Effect |
| --- | --- |
| Performance mode | "Save resources" reduces memory and heat; "Balanced" (recommended) suits most devices; "Fast" raises concurrency and battery use. The mode is device-local, so desktop values do not overwrite a phone |
| Pages per pre-translation request | Pages per request. More reduces the request count but increases per-request latency; too many can exceed the model's context |
| Translation request concurrency | Requests in flight at once. Lower it when rate-limited |
| OCR parallelism | Local recognition threads, 0 for automatic. Mobile limits concurrency automatically; the Japanese model uses one worker on mobile. Lower it if the device heats up or stutters |
| Image download concurrency | Images downloaded at once |
| Local OCR acceleration | Applies only to this device. Choose Automatic (the default), CPU only or a detected option. The setting shows the modes used for the last OCR run and any CPU fallback |

Automatic compares the built-in text detector on the same input on this device. The first run may take longer. Subsequent runs use acceleration only if results match and detection is faster. Line recognition and optional bubble detection stay on the CPU.

Manually selecting DirectML or CUDA can accelerate full-page text detection and optional bubble detection. Recognizing individual lines stays on the CPU because sending many small images to the GPU can slow it down. On Apple and Android devices, manual selection can also apply to supported recognition models. OCR falls back to the CPU if a mode fails. This setting has no effect on online translation or text removal.

Apple provides Core ML as part of the operating system and may use the CPU, GPU or Neural Engine depending on the device and model. XNNPACK optimizes CPU inference through the existing runtime. Android's NNAPI is available for manual selection only. Phones and Apple devices need no extra acceleration download. HarmonyOS currently uses the CPU. Only modes that pass the device check are offered. Several modes can appear for one OCR run. The list does not measure GPU utilization.

Windows x64 offers optional DirectML and CUDA packages. Linux x64 offers CUDA. In Local OCR acceleration, check the package size and select the download icon. You can track progress, cancel or retry a failed download. After installation, choose an available mode. Packages stay on this device and are downloaded only on request.

One package is enough. DirectML is Microsoft's GPU acceleration interface for Windows. It works with compatible DirectX 12 graphics from NVIDIA, AMD or Intel, including integrated graphics. Try DirectML first on Windows if you don't have CUDA installed. It requires neither CUDA nor cuDNN.

CUDA is an option if you already have a compatible NVIDIA GPU and driver, CUDA 12.x and cuDNN 9.x. If a package is installed but unavailable, check the hardware, drivers and runtime libraries, then restart VeneraX.

Changing the pre-translation batch size or concurrency switches Performance mode to Custom. Changing Local OCR acceleration preserves the performance mode. Each text line is erased using a tight region and the translated text is kept inside its own area, reducing damage to characters and backgrounds. Complex artwork, very long sentences and unusual layouts can still need a retry or the Color patch fallback.

"Translation prompt" replaces the built-in prompt. The built-in one asks for natural dialogue, reuse of already-agreed character names, and a report of proper nouns new to the page — requirements that cost input tokens on every request. A small self-hosted model that cannot afford them can be given a shorter prompt, at the cost of translation quality and consistent naming across pages. When writing your own:

| Placeholder | Replaced with |
| --- | --- |
| `$target` | The target language name, e.g. "English"; for a custom target language, the name entered when adding it |

Two things must stay in the prompt or the feature stops working. First, ask the model to output only a JSON object like `{"lines":[{"id":0,"text":"translation"}]}` with each id appearing exactly once — the app uses those ids to put each translation back in its own bubble, and a reply it cannot parse fails the page. Second, if you want names to stay consistent, tell the model to reuse the renderings given in the `glossary` field and to return newly seen proper nouns in a `names` field. Clearing the field and saving restores the built-in prompt. The setting travels with your backups across devices.

<!--anchor:translation-limits-->
### Things to know

- Marked experimental: recognition and translation can both fail, most visibly on long text and unusual layouts.
- VeneraX uses Manga OCR for horizontal and vertical Japanese manga text. The initial download includes an encoder, a decoder and a vocabulary, totaling about 460 MB.
- Inference is CPU-only, so pre-translating on mobile causes noticeable heat and battery drain. Run it while charging.

## Import local comics

Open **Local → Import**. For a series with one PDF per volume, choose **Import folder** and select the folder that directly contains the PDFs, or choose **Import files** and select a ZIP containing them. Each PDF becomes a separate comic named after the file. Pages are converted to images in the local comics directory. Conversion needs extra space. Password-protected PDFs are unsupported.

On iPhone and iPad, **Import files** also lets you select multiple PDFs or comic archives at once. Try this if the system picker does not return the selected folder. If some files fail, successfully imported comics stay in your library.

## Portable mode on Windows

Go to **Settings → Downloads & storage → Storage locations → Portable mode**. This option is off by default. When on, VeneraX stores settings, comic sources, favorites, reading progress, OCR models and default downloads and cache in `UserData` inside the app folder. Custom download and cache folders outside the app folder stay where they are. Check those paths after switching computers.

1. The first time you turn it on, choose **Copy existing data** to keep your reading progress. **Start fresh** creates an empty portable profile and keeps your original data in the system folder.
2. Quit all copies of VeneraX, including any in the system tray, then reopen the app. If you chose to copy your data, confirm on the original computer. The app shows progress and opens the main screen after verifying the copy.
3. If copying stops or fails, check free space and write access to the app folder. When you reopen VeneraX, you can retry or continue using the original data in the system folder.

**Before moving to another computer**, check your data in portable mode. Fully quit VeneraX and copy the entire app folder. VeneraX recognizes portable mode automatically. The folder may contain sign-in details and API keys. Keep it in a trusted location.

Copying keeps your WebDAV settings. Both copies may sync with the same cloud backup or use the same custom folders. For independent profiles, choose **Start fresh** and set up separate sync and storage locations.

**Turning off portable mode** switches back to the system folder after restart. Switching keeps both copies separate and leaves the contents of each intact. If you see older reading progress, turn portable mode back on and restart to resume where you left off in the portable copy.

<!--anchor:cache-directory-->
## Comic cache directory

Use this to put images cached during online reading on a drive or directory with more free space. Settings → Downloads & storage → Storage locations → "Comic cache directory" → "Set": choose a folder or enter an absolute path the app can write to, such as `D:\VeneraCache`. Saving checks the path and write access and automatically creates missing folders. The setting shows the active path and adds an "After restart" path when a change is pending. Choose "Use default" to clear the input, then save to restore the default location on the next launch.

| Location | Contents |
| --- | --- |
| `<entered path>/venera-cache/cache` | Cached comic images |
| `<entered path>/venera-cache/cache.db` | The matching cache index database |

Enter the parent directory; the app appends `venera-cache/cache`, so do not append it yourself. Keep unrelated files out of the app's `venera-cache` directory. A directory with that name containing unrelated data, or cache subdirectories that are links, may be rejected. If the path is unavailable, check that it is absolute, the drive is connected, and permissions and existing files allow its use.

- **Restart required**: saving does not change the cache used by the running app. Fully quit and restart to use the new location.
- **Old cache is kept and is not moved**: the app accumulates a new cache at the new location. To free the old cache's space, use Settings → Downloads & storage → "Clear Cache" before switching and restarting.
- **Clearing uses the currently active location**: "Clear Cache" clears only the cache used by this run, without searching earlier locations or clearing the parent directory you entered. After editing the path but before restarting, it still clears the old location; after a startup fallback, it clears the default location.
- **Restore the default**: clear the path, save and restart. Old cache in the custom directory is kept.
- **Startup fallback**: if the custom path is unavailable at startup, the app shows an error and uses the default cache directory for that session. The saved custom path is kept. Fix the path or permissions and restart to try it again.
- **Image cache only**: downloaded comics, translation recognition models and other app data are not moved. Downloaded comics have a separate local comic storage path setting.
- **Device-local setting**: cache paths do not sync between devices; configure each device separately.

<!--anchor:favorite-folders-->
## Favorite folders

When creating a folder, "Parent folder" determines its level. "None (top-level folder)" means it is not inside another folder; it does not determine its position in the list.

"Folder position" defaults to "First at this level"; you can also choose "Last at this level". When creating from local favorites, "After ‘folder name’" is available if the selected folder has the same parent. The new folder appears after that folder and all its subfolders. Changing the parent resets this choice to "First at this level" if the reference folder is no longer at the same level.

"New Subfolder" uses the corresponding folder as its parent. "Import from file" in the creation dialog also uses the selected parent and position. Existing folders keep their relative order, and their comics are unchanged.

<!--anchor:collections-->
## Collections

Combines comics published separately — volumes, parts, seasons — into one comic for reading. A collection has one cover, one chapter list and one reading position, and a single favorite/follow entry. Members may come from different sources.

The original comics are unchanged; the collection is an additional entry point.

<!--anchor:collection-create-->
### Creating

In bulk:

1. In a regular comic list, long-press a comic (or right-click on desktop) → "Multi-Select", then select the parts of one work. In local comics and local favorites, long-press enters multi-select directly.
2. Toolbar more menu → "Add to collection".
3. Choose "New collection" as the target and enter a name (empty uses the first comic's title).
4. Choose a chapter layout and confirm.

Individually: on mobile, long-press a comic → "Add to collection"; on desktop, right-click → "Organize" → "Add to collection". The more menu on a comic's detail page also offers "Add to collection" directly. Regular comic lists on mobile expose this action when swiped left; favorites and history lists have different swipe actions.

Two options are offered when adding: file the new collection into a favorite folder, and "Un-favorite the added comics" so only the collection remains in favorites.

<!--anchor:collection-layout-->
### Chapter layout

- **Merged chapters**: all members' chapters in one list. Use when each comic is a single instalment or volume.
- **Chapter tabs**: one tab per comic, each managing its own chapters. Use when each comic has multiple chapters of its own.

Either can be changed at any time; read progress and downloaded chapters are unaffected.

<!--anchor:collection-edit-->
### Editing

Collections appear in the "Collections" card on the home page, hidden while none exist. To move or hide it: Settings → Appearance & layout → Home Page Layout, in the page's "Layout and navigation" group.

From the collections page, menu → "Edit":

- **Collection name**: empty uses the first comic's title.
- **Cover**: the first comic's cover, an image file, or any member's cover. A member showing "Open it once to load its cover" has no cached cover yet; open that comic once.
- **Chapter layout**.
- **Order**: drag the handle on the right. Member order is chapter order, which corrects a source that lists the parts out of sequence.
- **Members**: each member's menu renames it within the collection, opens it on its own, or removes it from the collection.

On a collection's detail page using "Chapter tabs", long-press a tab (right-click on desktop) to rename, reorder or remove that member without opening the editor.

<!--anchor:collection-limits-->
### Limitations

- Collections cannot be nested.
- Deleting a collection keeps its comics, removing only the collection and its favorite and history entries.
- A member shown in red as "Unavailable" has an uninstalled source or missing local files; remove it or restore the source.
- A collection's update time is the newest among its members.
- Collection settings and custom covers are included in backup and sync.

<!--anchor:auto-page-turning-->
## Auto page turning

Open the menu while reading and tap "Auto Page Turning" in the bottom bar to start it; tap it again to stop.

- **Gallery modes**: turn a page at a fixed interval, 1–20 seconds, 5 by default.
- **Continuous modes**: "Auto page turning mode" offers "Turn pages" or "Scroll". "Scroll" moves the page at a steady speed, 1–30, 15 by default. The speed is relative to the image width, so a level reads at the same pace on phones, tablets and desktop.

Change the interval, mode and speed in Settings → Reading settings → Auto turning & preload, or reader menu → Settings → Auto turning & preload. Like other reading settings, they can be set per comic or per device.

While it runs, opening the menu shows an extra row above the bottom bar: adjust the interval or speed there, or tap "Stop". Changes are saved to the settings.

- **Pauses automatically**: while the menu, a popup or another page is open, or while the app is in the background. The countdown starts again when you return.
- **You take over**: in scroll mode, a touch, drag, mouse wheel or tap turn takes over, and scrolling resumes shortly after you let go.
- **Waits for loading**: a page that is still loading is waited for, not skipped. In page mode, a manual page turn or a newly loaded chapter restarts the countdown.
- **Stops at the end**: at the end, or when a chapter fails to load, it stops and shows a notice.
- **Screen stays on**: the screen stays on while it runs (phones and tablets only).

To keep the screen on without auto page turning, turn on Settings → Reading settings → Display settings → "Keep screen on while reading". Phones and tablets only, off by default, and it can be set per comic or per device.

<!--anchor:eink-->
## E-ink screens

Settings → Reading settings → "E-ink screen". These settings stay on this device and are not synced, so a phone does not start flashing on every page turn.

**Full refresh on page turn**: after a page turn settles, a solid color briefly fills the screen so the e-ink panel redraws every pixel and clears the ghost of the previous page. Gallery modes only.

| Option | Effect |
| --- | --- |
| Refresh color | White (default), Black, or Black, then white |
| Refresh every N pages | How often to refresh, 1–10, 1 by default |
| Refresh duration (ms) | How long each color is shown, 50–1000, 150 by default |

If some ghosting remains, try a longer duration or "Black, then white".

**Ripple page turn**: shown only on iReader devices running SmartOS 4 or later. In gallery modes, tap and key page turns use the device's own ripple effect in place of the slide animation, following the reading direction and screen rotation. Dragging a page with your finger is unchanged. "Ripple speed" offers Slower, Standard or Faster. A page that is due for a full refresh skips the ripple.

Neither feature has had much testing on real devices yet. If the refresh has no effect or the ripple runs the wrong way, please report your device model and system version.

<!--anchor:gestures-->
## Non-obvious controls

Some actions are available through long-press or swipe. Comic lists also support right-click on desktop, while the detailed list on mobile has an "Actions" button for the comic menu. The detail-page buttons below use long-press.

Lists and favorites:

- In regular comic lists, long-press a comic (or right-click on desktop) to open its action menu. On desktop, favorite, collection and read-later actions are grouped under "Organize".
- Swipe a list row: quick actions vary by page; on mobile, swipe left in a regular comic list to add to a collection.
- In regular comic lists, choose "Multi-Select" from the action menu for bulk actions. In local comics and local favorites, long-press enters multi-select directly.
- Long-press empty space on the home page: rearrange or hide home sections.

Comic detail page:

- Long-press the cover: save the cover image.
- Long-press "Favorite": skip the folder panel and file it into the default folder.
- Long-press "Pre-translate": open the translation menu (pre-translate, glossary, re-translate).
- Long-press the title or a tag: copy the text.
- Long-press a chapter: enter chapter multi-select for bulk mark-as-read, download or re-translate.
- Long-press a chapter tab (collections only): rename, reorder or remove that member.

**Custom tap regions in the reader**

- Open Settings → Reading settings → Gesture settings. The single "Custom tap grid" editor shows a preview even when switched off; to apply the layout, enable the switch or edit a region or choose a preset. Tap any of the nine regions over the reader preview to choose "Previous page", "Next page", "Toggle toolbar" or "No action". A dash indicates a no-action region. The previous and next actions refer to reading order, not screen direction.
- Choose "Anti-accidental tap preset" to make only the center cell toggle the toolbar, with all eight other cells set to "No action". At least one toolbar cell must remain. "Restore default grid" uses the current reading direction and page turn mode, including reverse. For vertical reading, the top row and middle-left region turn backward, the bottom row and middle-right region turn forward, and only the center toggles the toolbar. Horizontal reading uses the leading and trailing columns, and the top-middle and bottom-middle regions turn backward and forward respectively. Reverse swaps previous and next; if page turn mode is "Off", the center-only preset is used.
- While the grid is enabled, it overrides "Page turn mode", including when that mode is "Off"; disabling the grid restores the previous tap-to-turn settings. "No action" neither turns pages nor changes toolbar visibility. If the toolbar is already open, the other three actions dismiss it first instead of turning pages. Double-tap zoom, long-press and swiping remain available according to their own settings. On chapter comment pages, taps do not open the toolbar.
- Previous four-edge settings are retained, but the new grid is the only custom editor. While the grid is off, an existing active edge configuration works exactly as before (top/bottom priority, fallback to an adjacent edge or the toolbar). Enabling the grid for the first time approximates those actions at the centers of the nine cells; the old 30% edge boundaries differ from thirds, and existing saved grids take precedence. Turning the grid off restores the original settings. Use the grid's "No action" for a true no-op.
- Like other reading settings, the grid can be customized globally, per device or per comic.

**Long-press gestures in the reader**

- In Settings → Reading settings → Gesture settings, set "Long press action" to "Image actions". Hold an image still for about 0.7 seconds, then release to open the menu. Swipe to cancel and turn the page, even after you feel the vibration.
- On phones and tablets, "Vibrate on image long press" is on by default. A light vibration tells you when to release if your device supports it. You can turn it off globally, per device or per comic. The menu still works with vibration off.
- Other options for "Long press action" are "Zoom image" and "Not enable". On desktop, right-click an image to open the menu.
- Choose "Set as cover" in the image menu to use the full original page as the comic's cover without downloading it separately. To use the default cover again, open the More menu on the comic detail page and choose "Restore default cover".
