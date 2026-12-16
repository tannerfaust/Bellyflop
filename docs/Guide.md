# Using Bellyflop

## Your first minute

**Control mode.** Review is the default. Pick **Full Access** in the bar or **Settings → Controls** to run commands and model steps without approval, including in Live. This persists after quitting. Actions can send messages or delete data immediately. The classifier can still block actions. Sharing prompts and usage limits remain. Double Escape stops work. Choose Review to restore action prompts.

**Open websites.** In the ordinary bar or by voice, try `Open Safari and YouTube there`, `Go to GitHub in Firefox` or `Open example.org in Chrome`. Safari, Chrome, Edge, Brave and Firefox support common site names and simple HTTPS domains. For a specific page, include the full HTTPS link, such as `Open https://example.org/docs/Getting-Started in Safari`. The direct route preserves path case and excludes query strings, credentials and fragments. You can follow a successful browser command with `Wikipedia instead`. Review and Assist show the address first. A successful handoff means the browser received the request. The page may still be loading.

**Describe a form in your own words.** With the page open, press **⌃⌥Space**. Type or use **⌘D** to say “Put Jordan Lee in Full name and New York in City, then click Preview details.” You can also say “Set City to London” or “Check the Newsletter box.” If the command bar has taken focus, you can name the open browser, for example “In Safari, put London in City.” Keep that tab visible. Bellyflop stops if a different app is in front. Use ordinary voice input for these requests. Live has a separate model and control path.

Bellyflop looks for visible, uniquely labelled controls and skips unrelated fields. It can fill empty text fields, set checkboxes and finish with a named button or link. Ask for a final click only when you intend to activate that control. The page may submit or save immediately. Review asks about each step. Double Escape stops subsequent steps and leaves earlier edits in place.

The direct route supports up to six steps in the current window. A missing label, covered control, existing text or page change can stop a task. For a custom widget, bring it into view and select it first. Use a separate “Type” request for the exact text. Other requests may go to your selected planner.

**Fill labelled fields.** Select the first empty field. List the fields in Tab order, for example `Fill form: First name=Jill Lee, City=New York`. For simple one-word names and values you can say “Fill in the form with name Jordan and city London”. Use up to six fields. Commas separate entries. Each field must expose a matching accessible name and character count. Bellyflop checks the length after typing, then uses Tab between fields. It sends no Return or Submit command. If a check fails, earlier edits remain. Check them before continuing. For a custom editor, focus each field and use separate `Type` and `Press Tab` commands. Words after `Type` are literal.

**Follow a pointer.** With Text or Vision, try `Point to Export`, then `Click it` within a minute. Bellyflop looks up that label again on the same display in the same app. Missing or duplicate labels stop the click.

From a blank document, click where you want text to go. Press **⌃⌥Space**. In **Review**, choose **Type text**, add `hello` after `Type ` and press Return. Check the app and text, then click **Allow once**. Continue typing directly in the document. If you change fields during review, select the right field and use **Edit request** for a fresh review.

**Open Safari** and **Find in app** also prepare editable drafts. For example, select **Find in app** and enter `Terms and conditions` after `Find: `. Press Return to run the draft. Find opens the active app’s Find bar with **⌘F**. In Review, check the shortcut first, then the search text. Bellyflop only offers the text when a new Find field appears in the same window. It never presses Return to submit a search. If Find was already open before the request, click its field and use `Type` instead.

**Search for a phrase.** Try `On this page, find the words pine ridge` or `Find “Wait, then press Return!” in the active app`. The bar offers an editable Find command. Quotes keep punctuation and spacing inside the search.

**Enter exact text.** Try `Enter ‘Blue note’ here` or `Put «First  line!» in the active field`. Accept the editable Type command with ⌘Return, then press Return to review. If you already know the text, use `Type: 74`. The command `Type in 74` includes the word “in”.

**Correct a typing review.** Choose **Edit text** to withdraw a pending typed command. Only the words to type are editable, even with Select All. Select the destination field, return to the bar and press Return for a fresh review. **Show command** lets you change the whole command. Edit text is hidden while another draft is in progress.

**Correct a pending search.** While reviewing the search text, type a replacement such as `Find: velvet.` in the bar and press Return. Check the new text before allowing it. This keeps the verified Find field and avoids a second ⌘F. A new spoken request, a field change or Stop ends this correction.

These built-ins work with **Screen off**. App input requires Accessibility. **Guide** only explains and annotates. Pick **Review** to control apps. **Settings → Start** shows the selected planner, speech engine, Live engine and any action reviewer. The microphone button listens for ordinary commands. **Live** asks separately to share the entire display and processes voice and screen together.

## The command bar

The bar opens on launch. If the shortcut is unavailable, Settings opens instead. You can always use the wave in the menu bar or the Dock. Drag the diver to a top corner or the middle of your display. Right-click the wave for Settings, Stop, New session and Quit. Closing the bar stops listening and clears drawings. It preserves the draft and recent conversation until you reset or quit.

Type `Move down a bit` in Review. The bar shows which model Return would ask. If you see **Edit “Scroll down”**, click it or press **⌘Return** to change the draft. Check the new text, edit it or choose **Undo** to restore your original words. Press **Return** to submit what's now in the field. Suggestions run locally as you type. They never submit a command or approve a step.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/Offer.png">
  <img src="images/OfferLight.png" width="508" alt="The editable Scroll down suggestion and the model that will receive the original request">
</picture>

If your planner needs setup, press Return on an unfamiliar request to see commands you can prepare locally. Nothing runs when you pick one. For example, choose **Point**, enter the label and press Return. **Open** prepares an exact app launch. If prompted, put the whole name in quotes. **Find** keeps a phrase like `terms and conditions` together. Use **Undo** to restore what you wrote.

You can pick another command even when the bar suggests one. For example, if `Bring up Calendar` offers **Open Calendar**, select just `Calendar` and choose **Type selection** (⌥⌘2) or **Find selection** (⌥⌘3). Check the new draft before pressing Return. **Undo** (⌘0) restores the original request. The regular Type and Find buttons still work with no selection.

If the field changes while you submit, Bellyflop keeps the visible words for a fresh review. Check them and press Return again. During **Edit text**, even words like `Open Calendar` stay literal until you choose **Show command**.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/Choices.png">
  <img src="images/ChoicesLight.png" width="508" alt="A request kept in the command bar with seven editable choices and their keyboard shortcuts">
</picture>

**Set up AI** opens Models and keeps your draft. Read and Point need Text or Vision. Guide can explain or draw. Switch to Review to control apps. If action checks are enabled, finish setting up the classifier before using controls.

| Shortcut | Result |
| --- | --- |
| ⌃⌥Space | Open or refocus the bar. Press again while focused to hide it. Change the shortcut in Controls. |
| Return | Submit the draft. At a budget pause, continue the pending task and keep the draft. Check the pending text first. |
| ⌘Return | Replace the draft with the visible suggestion for editing. |
| ⌘1 through ⌘8 | Choose the command with that number when the choices are visible. |
| ⌥⌘2 or ⌥⌘3 | Prepare Type or Find using the selected words when those options appear. |
| ⌘0 | Restore your original request when the numbered Undo shortcut is visible. |
| ⇧⌘D | Start or stop Live in the bar. Each new session asks before sharing. |
| ⌘D | Toggle the microphone while the bar has focus. In Live, screen sharing continues. |
| ⌘, | Open Settings at Start. |
| Esc twice within a second | Cancel work and stop listening. Global keyboard monitoring requires Accessibility. |
| ⌘W | Close the focused bar or settings window. |

If the app or display changes while a task waits, Bellyflop stops. After navigation, check the new destination before choosing **Share here** for a hosted planner.

Start in another app before invoking the shortcut. If the bar overlaps a control, move it aside. Bellyflop observes the display under the pointer. A moving target, a focus change or a protected application can cause an action to stop.

## Try these

| Type or say | Expected behavior |
| --- | --- |
| `Help` | List built-in examples. |
| `Open Calculator` | Launch an app by name. Quote the exact title for unusual names, such as `Open “No Agenda”` or `Open “paper studio”`. |
| `12.5% of 84` | Calculate a simple two-number expression locally. |
| `Note Review before lunch` | Put a note on the current display. Hover for its close button. |
| `Make the text larger` | Enlarge the most recent note. Use “Make it smaller” to reduce it. |
| `Make the background red` | Recolor the most recent label. Try “Make the text white” or a hex color. |
| `Remove last drawing` | Remove one annotation. You can also hover and use its close button. |
| `Draw pointers to both Save and Cancel` | Ask your model to return up to six related marks in one reply. |
| `Read screen` | Return locally recognized text. |
| `Circle Export` | Mark a visible text match. Descriptive requests can fall back to the planner in Guide mode. |
| `Point to File` | Place a labeled pointer. |
| `Watch for Ready` | Look for a whole label locally for up to 30 seconds. “Not ready” won’t match. |
| `Watch until the download finishes` | Ask a model to check the condition. After a wait, identical text and image inputs cost no extra model call. Every observation counts toward the step limit. |
| `Click Search` | Find a unique exact match. Review and Assist ask before clicking. |
| `Where is the “Reading List” button?` | Point to one complete line matching the quoted text. |
| `Click the “Save As” menu item` | Review a click on the matching line. Quoted text must match spacing, case and punctuation. A missing or duplicate line stops the request. |
| `Scroll up 300 pixels` | Request 1 to 2,400 pixels in either direction. “Scroll down a little” requests 180 pixels. The app controls the actual distance. |
| `Scroll down` | Scroll at the pointer, or near the center if the pointer is over the bar. |
| `Find: Terms and conditions` | Use the entire phrase as search text. Words such as “and” and “then” stay in the query. |
| `Search for Coral` | Open Find in this app and propose typing `Coral` in the new search field. |
| `Find on page` | Open Find in the current app without entering any words. For an app named Find Bar, use `Open “Find Bar”`. |
| `Press ⌘F` or `Press cmd+f` | Propose a shortcut in the target app. Key names like `Page Down` and `Shift Tab` also work. Shortcuts use US physical keys. |
| `Type Привет, мир!` | Propose typing the exact line without replacing the clipboard. |
| `Clear drawings` | Dismiss all current annotations. |

Both watches stop if a new observation comes from another app or display. Choose `Watch for` when you know the full label. Use `Watch until` for a condition that needs interpretation. Its limit counts observations. Skipping duplicate requests can reach the limit sooner.

Clicks must land in the reviewed app. A background window or a control owned by a separate helper may be refused. Bring the intended app to the front and check the label before trying again.

For screen commands, grant Screen Recording and separately choose **Text** or **Vision**. Text uses Apple Vision OCR locally. Vision sends the selected model a JPEG as well. **Off** still includes the active app name in model prompts. App input needs **Accessibility**. You can open the app’s location in Finder from Access if the system asks you to add it. Relaunch after granting access if macOS requests it.

## Live

The ordinary command bar, **On this Mac** Live and **Gemini Live** each keep their own unsent text. Leaving Live restores the command you were editing. Return to the same Live engine to finish a question. **New session** clears all three drafts.

<p><img src="images/Live.png" width="680" alt="Local Live settings, model verification and a microphone check"></p>

1. Open **Settings → Live**. On Apple silicon, choose **On this Mac → Install**. With speakers and microphone access, **Test microphone and model** plays a short question and uses a generated sample picture. For a hosted session, see [Gemini Live setup](Providers.md#gemini-live).
2. In **Access**, enable Screen Recording. Enable Microphone for speech. App input needs Accessibility, called **Device Control and Data Access** on some macOS versions. If a check stays empty, relaunch and locate the installed copy with **Show app in Finder**. If an older build’s switch is already on, remove only Bellyflop from that permission list, use **+** to select the current copy, then quit and reopen. A switch alone can refer to a previous [code signature](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements). Granting permission does not start recording.
3. Open an app with harmless content. Choose **Guide** in the command bar for explanations. Use **⌃⌥Space** to show the bar and **⇧⌘D** to open the sharing prompt. Check the recipient, hide private windows and notifications, then start. Turn off the microphone in the prompt to start with typing only.
4. Ask “What number is on the screen now?” Change it while speaking. On this Mac, brief previews can update while you talk. Pause for the final answer. Short turns under 24 seconds work best. Only finished requests can propose input locally.
5. Use **⌘D** to mute or enable the mic and the speaker button to interrupt a spoken reply. Muting keeps the screen connected. Use **Stop** or **Esc twice** to end sharing. Switching apps or displays also ends Live.

Live shares the whole display under your pointer, even with regular screen context Off. It lasts up to 30 minutes locally or 9 minutes on Google. **Review** and **Assist** both ask for approval before each control step. A remote classifier can receive text with separate consent. Check the target and action carefully. Say or type a new instruction to redirect the session.

In local **Guide**, try asking “What message just disappeared?” while a notification comes and goes. Wait for the final answer. Guide can use one intermediate image from the same spoken question, even if the screen returns to its starting state. Reading a detail can take a few extra seconds. It can miss events between captures or confuse several changes.

For commentary during silence, choose **Guide** and turn on **Live → Notice changes**. This option uses additional inference and may use paid tokens on Google. The local model compares two images at most once every four seconds. Brief changes can be missed.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/LivePlayback.png">
  <img src="images/LivePlaybackLight.png" width="508" alt="The Live bar during a spoken reply. Voice is paused, screen sharing continues, and the text field and Stop button remain available.">
</picture>

With **Speak replies aloud** enabled, **Voice paused · Screen on** appears during spoken replies and briefly afterward. The microphone stays open, but Bellyflop ignores speech to reduce echoes. Type a correction or press **Stop**. After you unmute with **⌘D**, wait for **Listening** before speaking.

**Step interrupted · Screen still on** means the current step paused. **Dismiss** clears that step and leaves Live running. To end Live, click **Stop**, press **Esc twice**, or type `Stop` and press Return. Typed Stop also works at the sharing prompt and during startup.

## Take over

While an ordinary task waits or retries, Bellyflop stops if the app or display changes. After a navigation step, a hosted planner needs permission to share a different app or a different display with screen data. Check the destination before choosing **Share here**.

At the halfway budget pause, typing **Stop** and pressing Return cancels work. Other drafts stay in the bar while the task continues. During a Live classifier pause, sharing continues. Press Return to continue review or use **Stop** to end Live.

When the bar labels an answer **Model report**, check the result in the other app before acting on it. A click on Save can reach the app even if the disk is full. **Model question** means the assistant needs clarification.

Moving your pointer or typing in another app pauses a running task. **Resume** starts a fresh observation and rechecks the action. You can use it until the first input begins. After that, use **Edit request** to avoid repeating a partially completed edit. Review buttons remain reachable while you move the pointer. Starting a new phrase withdraws a pending action.

## Voice

<p><img src="images/Listening.png" width="508" alt="Voice input with a live waveform and Stop button"></p>

Choose Apple Speech or Whisper under **Controls**. Start with the microphone muted. Press **⌘D** to listen and speak in short phrases. Pause to submit. **Stop** cancels the current task and microphone. Muting alone leaves work running.

- Apple Speech requires installed on-device recognition for your language and two permissions, Speech Recognition and Microphone. A stable partial phrase can launch a small set of common apps or clear marks. Disable early steps in Controls to wait for a complete phrase.
- Whisper needs only the microphone. Download multilingual Base in Controls or select a trusted whisper.cpp GGML model. Voice activity can pause a task before transcription. A turn ends after roughly 720 ms of quiet. Speak for less than 28 seconds at a time. Turn on **Show words as I speak** for interim transcripts. The full phrase determines the action. A recognized stop can interrupt immediately. The audio travels to the bundled helper through a pipe in memory.
- A typed correction supersedes the current spoken phrase, even if its transcript arrives later. A spoken Stop still cancels. A cancelled action may already have changed something. Inspect the app before retrying. To approve an edit, use **Allow once**. Spoken instructions cannot approve a pending action.
- In Review or Assist, interrupt a pending typing review with “Type” followed by the corrected words. Check the field before resubmitting. If a correction such as “Actually, Monday” is unclear, the bar asks you to repeat it and keeps it out of the planner. Stop still cancels.

A completed ordinary voice request such as “Type the word hello” proposes `hello`. For a literal line, enter `Type the word hello.` in the bar to keep `the word hello.` unchanged. Review the exact spelling and punctuation before approving. Speech recognition can add punctuation or mishear a word.

### Comparing screen changes during speech

In **Controls**, turn on **Compare labels while I speak in Guide**. Choose **Guide** and **Text** or **Vision** in the bar. This option requires built-in Ollama for the planner and any enabled classifier. It starts off.

While speaking, look for **Reading labels**. Ask “What was the progress percentage before this finished?” The Mac reads labels at intervals during the phrase. It keeps up to three sets of earlier labels for your question. A brief change can be missed. If you switch apps or displays during a phrase, Bellyflop can hold the request for you to check. Muting discards pending samples.

## Working with models

1. **Models → Planner** picks the model for open-ended instructions. The local runtime is optional. It binds to 127.0.0.1 on port 21438 and stops on a normal quit. The first download needs roughly 4 GB free for the runtime, Qwen3.5 2B and installation files. Leave extra working space.
2. **Models → Classifier** can use a different model to check actions. Give it rules such as “Review anything involving contacts.” Failure or malformed output stops the action. For Find, **Checks** shows the recipient. If sharing is already allowed, Return can send the search, app name, rules and proposed action to that checker before you approve the shortcut.
3. Use **Refresh** for available IDs, especially after changing models outside Bellyflop or interrupting a list update. If a chat endpoint cannot list models, enter its exact model ID. A missing or invalid reviewer setting holds the typed command in the bar. Choose **Set up checks**, then return to the draft. **Test model** can help verify compatibility. Testing a hosted model may incur a charge.
4. **Practice** uses a simulated palette without your saved instructions or classifier rules. Check the recipients before sharing sample data. With **Include sample image**, Apple Vision reads the labels from the drawing and the planner gets the picture too. Check that the ring lands on Coral and then Apply. A failed check means the model did not finish the task. No live app is affected.
5. **Session** shows recent actions and provider-reported tokens. The request counter includes retries and classifier calls. Short notices appear as usage advances. At the regular command bar’s halfway pause the mic turns off. Press Return or click Continue to carry on, or use ⌘D to continue with voice. Limits apply to the command bar. Practice has its own small budget. Test requests are separate. Provider billing is authoritative.

## Files and removal

The managed runtimes, Live assets, Ollama weights and default speech model live in `~/Library/Application Support/Bellyflop`. A custom speech file stays in its original location. For full removal, remove saved keys for each endpoint in Models and Live, quit the app, then move the app and its support folder to Trash. Remove permissions in Privacy & Security. Preferences use the domain `io.github.tannerfaust.Bellyflop`. External model servers are independent.

To free space for a single managed model, choose its exact ID under **Models** and use **Remove model**. Confirm the name. This control is unavailable for an existing external Ollama installation. The planner and classifier can share weights, so both may need a new selection after removal.
