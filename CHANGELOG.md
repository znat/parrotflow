# Changelog

## [0.22.0](https://github.com/znat/parrotflow/compare/v0.21.0...v0.22.0) (2026-12-29)


### Features

* a dragged row opens a gap where it will land ([d25103b](https://github.com/znat/parrotflow/commit/d25103b88a64f4dfe5c41a383bef6f691cf94243))
* a new term asks what it is after Yes ([6e66304](https://github.com/znat/parrotflow/commit/6e6630485b50dbc1b2c88f306a2a85bddd19494c))
* a new term asks what it is, right after you correct it ([57d6e8b](https://github.com/znat/parrotflow/commit/57d6e8b9ad52dfe7de8a5a80548568083fa655f0))
* a settings window that edits config.yaml in place ([5fcbb60](https://github.com/znat/parrotflow/commit/5fcbb60dff2eb63140dc1cb013027ef764ba7d0a))
* a settings window that edits config.yaml in place ([2b6477e](https://github.com/znat/parrotflow/commit/2b6477ec924c0c5ae941630bc32160e65d0a133a))
* a voice pill on each session's window, and a breathing focus glow ([#460](https://github.com/znat/parrotflow/issues/460)) ([7285948](https://github.com/znat/parrotflow/commit/72859484cba9cc233a078719d6f4d719cefbd255))
* after a pause, catch up one session at a time ([#448](https://github.com/znat/parrotflow/issues/448)) ([723d2fe](https://github.com/znat/parrotflow/commit/723d2fe3818d1d3c0abcb5d315cc8962c14b9c24))
* Cohere Transcribe writes dictations, Parakeet fills its gaps ([#465](https://github.com/znat/parrotflow/issues/465)) ([96c723e](https://github.com/znat/parrotflow/commit/96c723ef7f1ba4232e3d5cd6e1348875b56d26b1))
* drag transforms into, out of and around the pipeline ([162c98c](https://github.com/znat/parrotflow/commit/162c98c4edfa1d4ec18693dfa4109e8160251db1))
* drag transforms into, out of and around the pipeline in settings ([386fb7f](https://github.com/znat/parrotflow/commit/386fb7fd46fc03fdb125fe350ecbc4c7d4e529f2))
* edit a step's condition and a replace table, checked before saving ([a81db98](https://github.com/znat/parrotflow/commit/a81db98f48eaea028e132e45ef241d43a7cc85d2))
* fetch ParrotFlow's own disfluency taggers with tagger: built-in ([463351e](https://github.com/znat/parrotflow/commit/463351ea01079178994cdf37eec7d423009294c1))
* let a transform read a local word tagger ([82e14c8](https://github.com/znat/parrotflow/commit/82e14c8bd53c8ec3aa16fbf20f4bfed0cdfd4ddb))
* no gap under the row you grab, and a New Transform button ([c04ae6d](https://github.com/znat/parrotflow/commit/c04ae6d1909f686dccbbeb2fb3f779b14fbc3e04))
* one word tagger per language, with a check on each cut ([bcba9a9](https://github.com/znat/parrotflow/commit/bcba9a98e8cdc5b6b6d1d5020e82655e161b1470))
* pause one agent session, or focus on one ([#457](https://github.com/znat/parrotflow/issues/457)) ([42d45d0](https://github.com/znat/parrotflow/commit/42d45d097d336fecb973547697592fb764d2fece))
* record and transcribe a meeting, with each speaker labelled ([#474](https://github.com/znat/parrotflow/issues/474)) ([d76fe75](https://github.com/znat/parrotflow/commit/d76fe756a9302a95ba6d00ab3d01d32a44d7ac28))
* remove false starts with a small model, in English and French ([03925c9](https://github.com/znat/parrotflow/commit/03925c913cbaf8e073e2b9eca8be37e056a1d64f))
* skip the answer the voice is reading ([#446](https://github.com/znat/parrotflow/issues/446)) ([9613322](https://github.com/znat/parrotflow/commit/96133228f6ef712da06e2d13f60bbf5735d60281))
* spoken status lines are telegraphic and answers stop repeating you ([5697ed1](https://github.com/znat/parrotflow/commit/5697ed1f5b0a5f8af9d0a4e5009f5ee4d6d060ed))
* spoken status lines are telegraphic and answers stop repeating you ([c95897a](https://github.com/znat/parrotflow/commit/c95897afa69af11f03662f40d4b94586743b9801))
* the agents' local voice speaks each line in its own language ([#455](https://github.com/znat/parrotflow/issues/455)) ([097b107](https://github.com/znat/parrotflow/commit/097b10768bd4f3feb38c2ce9b1bfcd9b23c71279))
* the Claude app marks the speaking session on its sidebar row ([88153be](https://github.com/znat/parrotflow/commit/88153be7973d6dc7320a4fa919d8279e02553695))
* the Claude app marks the speaking session on its sidebar row ([4404486](https://github.com/znat/parrotflow/commit/4404486e0329f4125d5727a1bf8c821426fd072f))
* the Claude app's chat pane glows while its session speaks ([a2e474f](https://github.com/znat/parrotflow/commit/a2e474fe39de993b82d0c05e68ec1155e4aef63c))
* the Claude app's chat pane glows while its session speaks ([210e127](https://github.com/znat/parrotflow/commit/210e127a36e418b350f7803a0ef5f6c72d21cb41))
* the pill and panels glow, and a light runs round their edge ([#471](https://github.com/znat/parrotflow/issues/471)) ([b205062](https://github.com/znat/parrotflow/commit/b205062d024ac495720f07a885374fac23239b1d))
* the pill, launch panel and setup move to warm graphite and platinum ([#470](https://github.com/znat/parrotflow/issues/470)) ([40f1b0d](https://github.com/znat/parrotflow/commit/40f1b0d11e519b10a0281d180ac643ff043ad43f))
* the settings window edits the vocabulary ([bad9fa8](https://github.com/znat/parrotflow/commit/bad9fa85786c2b0ecb089d19d38ba987219b0f88))
* the settings window edits the vocabulary and its recorded sentences ([f2183cb](https://github.com/znat/parrotflow/commit/f2183cb8a874ec57202b5946404d5950bc3358b6))
* the voice names a session by its title, never its folder or id ([6c3931a](https://github.com/znat/parrotflow/commit/6c3931a99e2df86679e86881622c950ed0959b62))
* the voice names a session by its title, never its folder or id ([fda0438](https://github.com/znat/parrotflow/commit/fda04382e24510d84e393625928ba74281b38450))
* use the disfluency taggers by default ([6fdcaef](https://github.com/znat/parrotflow/commit/6fdcaef363ef5a9b5d88eafe7c324689bead8c9e))
* **voice:** the Claude app window gets the selected session's voice pill ([#461](https://github.com/znat/parrotflow/issues/461)) ([dedfb23](https://github.com/znat/parrotflow/commit/dedfb2362c6b490d1fc7d8d36b2c9a41ebcfd7ad))


### Fixes

* --claude-lines fails a line the model did not write ([2b3ceb9](https://github.com/znat/parrotflow/commit/2b3ceb9ef0174e9dd0c9bbb7e3afd9bc822a25fb))
* --claude-lines rejects broken patterns and empty case sets, and "ping" gets its -ing ([57f38b4](https://github.com/znat/parrotflow/commit/57f38b4f31ce0242d63c419e818597e6146af42e))
* "cans" is not a small word, and "and/or" is two of them ([bac23f0](https://github.com/znat/parrotflow/commit/bac23f0a4964e81561c89a59d6bc6144302e6590))
* "team" no longer becomes "Teams" while you write in Slack ([3c2f141](https://github.com/znat/parrotflow/commit/3c2f141bad06dc438b1be8d09e23d9a375d08279))
* "team" no longer becomes "Teams" while you write in Slack ([f1aea63](https://github.com/znat/parrotflow/commit/f1aea6367f28ee6e0a05e72ed7cc84297a16fa9e))
* "What" is no longer replaced by a sound-alike term such as UAT ([a68acbc](https://github.com/znat/parrotflow/commit/a68acbcaf9dbdc2db7b1c431ecc566d292aa46b6))
* "What" is no longer replaced by a sound-alike term such as UAT ([d22dfd5](https://github.com/znat/parrotflow/commit/d22dfd5ee6df17aa2600412bf232828d9d935100))
* "Will" said as a name can still become a colleague's "Wil" ([3390cc2](https://github.com/znat/parrotflow/commit/3390cc2c2a89627ea4086dbdbefc53677a3b6bf0))
* a background task's notice no longer makes the voice repeat the answer before it ([9a0183d](https://github.com/znat/parrotflow/commit/9a0183dce4230938e755ab63f7d268aeee5d312c))
* a condition field keeps its draft when the file changes ([f776791](https://github.com/znat/parrotflow/commit/f776791e666af0b0ae8a9a455a8f525f8e375ef6))
* a definition follows its term across rows ([c438005](https://github.com/znat/parrotflow/commit/c438005903e449461367b01bb0a003e6d7f3879c))
* a flow mapping with an escaped quote keeps its values when expanded ([f4ea691](https://github.com/znat/parrotflow/commit/f4ea6916e0f2362443c28020f6b0649ccbc80ada))
* a notice's turn still knows the last prompt the person typed ([2d4939e](https://github.com/znat/parrotflow/commit/2d4939e7c07d138689034ed611d8f3a25f69d611))
* a session keeps the name of the folder it started in ([5ad5d47](https://github.com/znat/parrotflow/commit/5ad5d47bd28b5d9ccfa6c328587cde6c412657de))
* a settings edit that changes nothing says so ([2e1a96b](https://github.com/znat/parrotflow/commit/2e1a96bcb38ed383c808007b3887e3c647deeff5))
* a spoken answer keeps the reply's closing question ([4905fc2](https://github.com/znat/parrotflow/commit/4905fc2b99c4d215a05d76d3e1e6b3880a31c0dd))
* a stray sound such as "f" is no longer replaced by a term like F# ([52c2b87](https://github.com/znat/parrotflow/commit/52c2b87964f266979d996659687735432cfb4d3e))
* a stray sound such as "f" is no longer replaced by a term like F# ([64532c3](https://github.com/znat/parrotflow/commit/64532c3988004d0c8fefacd7a7890e72028ac89d))
* answers no longer restate a reported check in the passive ([dccc1bd](https://github.com/znat/parrotflow/commit/dccc1bdce389199b23fbd6998152c1a72876acee))
* Cohere cuts long dictations at pauses, so words are not written twice ([1f9691e](https://github.com/znat/parrotflow/commit/1f9691e270ccd8b7ecd726faa99024b65f751213))
* Cohere no longer pastes a language you did not speak on short clips ([44eed40](https://github.com/znat/parrotflow/commit/44eed40f198e0013c68b27a8d25eaa3042c61f7b))
* context spelling no longer writes #thank-you over "Thank you" ([#463](https://github.com/znat/parrotflow/issues/463)) ([8a0af36](https://github.com/znat/parrotflow/commit/8a0af3637daa441d5de47d835f22c1abba175c13))
* context spelling respells accented names and a name said slightly off ([#468](https://github.com/znat/parrotflow/issues/468)) ([fa0c5d1](https://github.com/znat/parrotflow/commit/fa0c5d14d35c0dc431c3d7f70fd2a4115a2e6549))
* count the disfluency taggers on the loading screen ([d810d77](https://github.com/znat/parrotflow/commit/d810d77c2daa87aaae7a7901bd54b0cc9bcf5406))
* dictation keeps its capital after a line break in Slack ([#475](https://github.com/znat/parrotflow/issues/475)) ([faf3095](https://github.com/znat/parrotflow/commit/faf3095b706bd319f131e484a5b3192f5cc32837))
* do not wait for the parser when the sentence model is not loaded ([72e0c7d](https://github.com/znat/parrotflow/commit/72e0c7dbaf9206b79cc918e87f136a5182e75b3c))
* forget, typed examples and audio cleanup from the PR review ([5d08f4a](https://github.com/znat/parrotflow/commit/5d08f4ad141dba65dd91cd85984a7f7bd0b8d788))
* fusion no longer puts back a run Parakeet invented at a pause ([#467](https://github.com/znat/parrotflow/issues/467)) ([3c715b0](https://github.com/znat/parrotflow/commit/3c715b049f6789aeb563038f92284dcb74d12953))
* keep the full stop a cut takes with it, and CodeRabbit's other findings ([4380775](https://github.com/znat/parrotflow/commit/43807753a2361f80f06e3f75f0251d0f52dc6f35))
* long dictations no longer repeat a word or two around the 30s mark ([ecc2657](https://github.com/znat/parrotflow/commit/ecc26570afeecab4b89a7a684148656e73b66a51))
* misheard terms are corrected more often, with fewer questions ([bf7b781](https://github.com/znat/parrotflow/commit/bf7b781d6a8aa695ce6e527849ae0ae2eaf6a87f))
* misheard terms are corrected more often, with fewer questions ([f75c9b9](https://github.com/znat/parrotflow/commit/f75c9b9547ff40944b3b18647ffed004cb46460d))
* name every model on the loading screen, Cohere included ([9f1cb42](https://github.com/znat/parrotflow/commit/9f1cb42e98b7825f041b749aba2c252c6608d7f8))
* name every model on the loading screen, Cohere included ([ddc885b](https://github.com/znat/parrotflow/commit/ddc885bbc869a4109bb00a1e94b5b14a104e7b89))
* no full stop after a colon ([fb9670d](https://github.com/znat/parrotflow/commit/fb9670d4cfdc6bdd323a88caf017d09529a0056d))
* one new-term test for the pill and the panel, and definitions kept by row ([3d95038](https://github.com/znat/parrotflow/commit/3d95038d9cd4604c07f67522a4fe8046c3586322))
* one-sentence session reminders, and no "Quick update" intro ([#462](https://github.com/znat/parrotflow/issues/462)) ([e2dbc1a](https://github.com/znat/parrotflow/commit/e2dbc1ac4883f99b4c30314944b6d805f3db7338))
* pipeline edits from the window are checked, and two edge cases ([4f89f46](https://github.com/znat/parrotflow/commit/4f89f46c328660ff67731b86d69a02e63b5068b2))
* reach Ready within the launch preview's 20 seconds ([b23ffad](https://github.com/znat/parrotflow/commit/b23ffad5b61c1a85ed19064958f7c8c68389cdb1))
* retry Cohere when it writes outside fr/en ([52086b1](https://github.com/znat/parrotflow/commit/52086b1e912f47beedad7b6d4607b6acbd998907))
* second round of vocabulary review fixes ([c47b2ed](https://github.com/znat/parrotflow/commit/c47b2edd4a390d32760a33db19b1d8dcdf44d5a2))
* settings edits find keys inside flow parents and keep step comments ([dba2c2e](https://github.com/znat/parrotflow/commit/dba2c2efe73edcc273caf6743c360098182dc631))
* settings edits found in a local review ([a269309](https://github.com/znat/parrotflow/commit/a2693096cfd7ae4db930d27aeba1ea1c74e70691))
* settings edits from the PR review ([e86e304](https://github.com/znat/parrotflow/commit/e86e3042d79a7f30b253c9edf7755bb0c850474d))
* settings edits keep flow mappings, whole steps and the default model ([d77aa9f](https://github.com/znat/parrotflow/commit/d77aa9fca8d1c9bd7fbd9fde2714b8aeab761b17))
* settings edits keep model names, API keys and the file intact ([e192718](https://github.com/znat/parrotflow/commit/e192718145d4dae6240e49205b03dcef588cf25d))
* show Qwen's download when a config reload asks for it ([116a4cb](https://github.com/znat/parrotflow/commit/116a4cbc306347e7ba0ac930aad21227641b0936))
* spoken answers start with their content, never "Good news" or "Okay" ([e1b855b](https://github.com/znat/parrotflow/commit/e1b855be9e5c4912ca9ff627eb63909291d0fe99))
* the settings window follows the theme and accent color ([cd931ea](https://github.com/znat/parrotflow/commit/cd931ea093985f82bfac910e090c0f27d8d7aba5))
* the voice no longer repeats an answer after a background notice ([0e2d79b](https://github.com/znat/parrotflow/commit/0e2d79bb10b0b289a25740c29a208ae7f97f4f75))
* the voice no longer says a short word twice ([#458](https://github.com/znat/parrotflow/issues/458)) ([e11dd11](https://github.com/znat/parrotflow/commit/e11dd11d77d9530f36212a3d5ae61038399f1cc1))
* uses watcher, test dispatch and seed cap from the PR review ([d09124a](https://github.com/znat/parrotflow/commit/d09124a71c994d9c66820da39edf52ebf0e6fb36))
* vocabulary edits from the local review ([155a587](https://github.com/znat/parrotflow/commit/155a587337556497c5f3fabd4258b4e22e09e958))
* vocabulary edits from the PR review ([ea036d8](https://github.com/znat/parrotflow/commit/ea036d87f27a966b6af9c3106b611657e334134a))

## [0.21.0](https://github.com/znat/parrotflow/compare/v0.20.0...v0.21.0) (2026-12-08)

ParrotFlow now reads the whole sentence before it touches a word. Your names and terms land where you meant them. When it can't tell, it asks. When you meant the ordinary word, it leaves it alone.

### Highlights

* **Your terms, where you meant them.** Before, a vocabulary term was written wherever a word sounded close enough. Now a small judge reads the sentence and decides each place. With Supabase in your vocabulary, "we store the users in super base" becomes Supabase, and "the army built a super base in the desert" stays as it is. When the judge is unsure, the pill asks you instead of guessing. ([#452](https://github.com/znat/parrotflow/pull/452))
* **It learns from your answers.** Turn a term down for a word once, and it is not written there again. A spelling you taught it is written with more confidence. An ordinary word in the language you dictate in no longer triggers a question. ([#452](https://github.com/znat/parrotflow/pull/452))
* **Near misses get caught.** When the speech model almost heard one of your terms, ParrotFlow now notices and offers the term to the judge. Before, a term the speech model never quite wrote was lost. ([#452](https://github.com/znat/parrotflow/pull/452))
* **Names from the screen, even in an empty DM.** Context spelling now fixes a colleague's name in a Slack DM with no messages yet, and a name that is one sound off. ([#452](https://github.com/znat/parrotflow/pull/452))
* **AI model names, spelled the way their makers spell them.** "GPT OS 120B" becomes gpt-oss 120b, "Gemma two nine B" becomes Gemma 2 9B, and "Quinn 3.52 billion" becomes Qwen 3.5 2B. A name that is already right stays right, even at the start of a sentence. ([#452](https://github.com/znat/parrotflow/pull/452), [#454](https://github.com/znat/parrotflow/pull/454))
* **Dictation fits what is already in the field, again.** After "Done." you get " Then we ship it." After "I think" you get " then we ship it." You get a space where one is needed, a capital only where a sentence starts, and names keep their capitals. ([#453](https://github.com/znat/parrotflow/pull/453))
* **Fewer full stops in the middle of a sentence.** A pause after "a" or "I", or before a number, no longer splits your sentence in two. Two sentences are joined only when the joined one clearly reads better. ([#452](https://github.com/znat/parrotflow/pull/452))
* **Ghostty: the pill finds your prompt.** In a Ghostty pane with scrollback, the pill opens at the input line, not up in the history. ([#450](https://github.com/znat/parrotflow/pull/450))

### Upgrading

* **Nothing to do.** config.yaml is upgraded to version 7 at launch. `model_names` goes above the number steps, and `input` then `join` go at the end of the pipeline. The old file is kept beside it as `config.yaml.bak-v<N>-<date>`. Run `--upgrade-config` to see the change first. ([#452](https://github.com/znat/parrotflow/pull/452), [#453](https://github.com/znat/parrotflow/pull/453))
* **One download, then a cleanup.** The first launch downloads the new sentence model, Qwen3 1.7B (about 1 GB), and the vocabulary adapter (19 MB). Dictation keeps working on the old models until the new one has loaded. Then Qwen3 0.6B and Qwen3-Embedding are removed, freeing about 700 MB. ([#452](https://github.com/znat/parrotflow/pull/452))
* **The new vocabulary behaviour is on by default**, with no config line.

### For transform authors

* The `input` step publishes what the field holds around the caret: `input.before`, `input.after`, `input.ok` and more. `join` is a working example. ([#453](https://github.com/znat/parrotflow/pull/453))
* `model_names` publishes `protected`, every model name it recognised, so later steps leave their spelling alone. ([#454](https://github.com/znat/parrotflow/pull/454))
* A vocabulary term can carry a `definition:` that the judge reads, and `expect:` spellings for mishearings you know about. ([#452](https://github.com/znat/parrotflow/pull/452))
* Experimental: `transcription.vocabulary.packs` loads extra vocabulary files beside `vocabulary.yaml`, such as `~/team-terms.yaml` for a team's own names. It is off by default. ([#452](https://github.com/znat/parrotflow/pull/452))

[Every change since 0.20.0](https://github.com/znat/parrotflow/compare/v0.20.0...v0.21.0)

## [0.20.0](https://github.com/znat/parrotflow/compare/v0.19.0...v0.20.0) (2026-11-11)

### Highlights

* **Pause the voice, keep the answers.** Pause your coding agents' voice for every session at once: from the pill, from the menu bar (until you resume, for an hour, or until tomorrow 8:00) or with ⌃⌥P. Answers wait in a list, and Resume plays them from the sentence where the voice stopped. ([#442](https://github.com/znat/parrotflow/pull/442))
* **Quiet in meetings.** The voice pauses on its own while another app uses the mic, such as Zoom, Teams, Meet or FaceTime. After the call, the pill says how many answers wait. ([#442](https://github.com/znat/parrotflow/pull/442))
* **Dictate over the voice.** Holding the hotkey holds the voice, and it picks up where it stopped when you finish. Before, a dictation dropped the answers still to come. ([#442](https://github.com/znat/parrotflow/pull/442))
* **Hear an answer again.** Voice → Answers in the menu lists the answers waiting and the last 10 heard. Play again is instant: it reuses the audio. ([#442](https://github.com/znat/parrotflow/pull/442))
* **Spoken answers that answer.** The spoken version now grows with the answer, up to about eight sentences for a long report, and starts with what answers your request. It reads the whole reply, tables included. ([#443](https://github.com/znat/parrotflow/pull/443))
* **One voice per session.** Each agent session speaks with one of six local voices, so you can tell them apart by ear. ([#433](https://github.com/znat/parrotflow/pull/433))
* **The glow stays on the right window.** The glow around the speaking session sits behind the windows in front of it, comes back after the app restarts, and stays on the session's own pane. ([#435](https://github.com/znat/parrotflow/pull/435), [#444](https://github.com/znat/parrotflow/pull/444), [#445](https://github.com/znat/parrotflow/pull/445))

### Upgrading

* Nothing to do. config.yaml is upgraded to version 5 at launch: the voice lines of the shipped example are replaced if you left them unchanged, and the old file is kept beside it as `config.yaml.bak-v<N>-<date>`. ([#433](https://github.com/znat/parrotflow/pull/433))
* The voice is still off by default. Set `voice.enabled: true` in config.yaml to hear it. New settings, with defaults: `voice.pause_key` (⌃⌥P, or `none`) and `voice.pause_during_calls` (true). ([#442](https://github.com/znat/parrotflow/pull/442))
* A remote voice other than Gemini needs its voice names in `voice.speech_voices`. `--check-config` says so. ([#433](https://github.com/znat/parrotflow/pull/433))

[Every change since 0.19.0](https://github.com/znat/parrotflow/compare/v0.19.0...v0.20.0)

## [0.19.0](https://github.com/znat/parrotflow/compare/v0.18.0...v0.19.0) (2026-11-09)

### Highlights

* **Hear what your coding agent does.** ParrotFlow can speak what Claude Code, Codex and mini-swe-agent are doing, and read you a short version of each answer, with a voice that runs on your Mac. It is off by default: set `voice.enabled: true` in config.yaml. ([#430](https://github.com/znat/parrotflow/pull/430), [#432](https://github.com/znat/parrotflow/pull/432))
* **Fewer wrong names learned.** A corrected name is offered only when it sounds like what you said, and an ordinary word you keep no longer becomes a person. ([#407](https://github.com/znat/parrotflow/pull/407), [#408](https://github.com/znat/parrotflow/pull/408), [#423](https://github.com/znat/parrotflow/pull/423))
* **Cleaner corrections.** Restarts and "I mean…" corrections are cut more reliably, and full stops a pause put mid-sentence are repaired. ([#396](https://github.com/znat/parrotflow/pull/396), [#398](https://github.com/znat/parrotflow/pull/398), [#399](https://github.com/znat/parrotflow/pull/399), [#406](https://github.com/znat/parrotflow/pull/406))
* **Names with numbers come out right.** With `serve1` on screen, "serve one is down" is written "serve1 is down". ([#403](https://github.com/znat/parrotflow/pull/403))
* **Smaller and lighter.** The first download is 84 MB smaller, the next launch frees about 617 MB of old caches, and the vocabulary uses 125 MB of memory instead of 497 MB. ([#386](https://github.com/znat/parrotflow/pull/386))

### Upgrading

* Nothing to do. config.yaml is upgraded to version 4 at launch, and the old file is kept beside it as `config.yaml.bak-v<N>-<date>`. `--upgrade-config` shows the change first. ([#400](https://github.com/znat/parrotflow/pull/400), [#432](https://github.com/znat/parrotflow/pull/432))
* ⚠ **Breaking:** `clause_decider`, `slot_gate`, `portrait` and `slot_floor` are no longer read. A config that has them still loads, and `--check-config` names them so you can delete them. ([#386](https://github.com/znat/parrotflow/pull/386))

### For transform authors

* A transform can ask for the parse, the parser's word vectors and Qwen's sentence readings, and a script declares what it needs. ([#393](https://github.com/znat/parrotflow/pull/393), [#394](https://github.com/znat/parrotflow/pull/394), [#397](https://github.com/znat/parrotflow/pull/397), [#401](https://github.com/znat/parrotflow/pull/401))
* The envelope has a JSON Schema and Python types, and opted-in transforms run in a warm Python worker. ([#402](https://github.com/znat/parrotflow/pull/402), [#404](https://github.com/znat/parrotflow/pull/404), [#405](https://github.com/znat/parrotflow/pull/405))
* `github_refs` ships as a script, for split numbers and lists. ([#370](https://github.com/znat/parrotflow/pull/370))

[Every change since 0.18.0](https://github.com/znat/parrotflow/compare/v0.18.0...v0.19.0)

## [0.18.0](https://github.com/znat/parrotflow/compare/v0.17.0...v0.18.0) (2026-10-12)


### Features

* every app's window is read at the press, so context spelling can use the terms on screen in any app. Set `transcription.context.every_app: false` to read only terminals and Slack ([#364](https://github.com/znat/parrotflow/issues/364)) ([178ede7](https://github.com/znat/parrotflow/commit/178ede7526f97644ab1cac9f34c47f310c694e06))
* password managers, Keychain Access, System Settings and password fields are never read ([9f603ef](https://github.com/znat/parrotflow/commit/9f603ef1985826ee142bad053442f50048e19b68))
* Chrome pages and Electron apps such as Notion, Claude and VS Code are read by their main content, not their navigation ([b7e23a8](https://github.com/znat/parrotflow/commit/b7e23a8a48d09cec71b30d6c78745cf2e221cc6c))
* Teams and Outlook get their own screen readers. An Outlook reply reads the mail it quotes ([0ad4851](https://github.com/znat/parrotflow/commit/0ad48516e123ecd53d4626350b9aadefc8252e8e)) ([4157d3c](https://github.com/znat/parrotflow/commit/4157d3c6cd354311e3ba542897ccc68c731f4f1b))
* the Codex app is read at the press ([9349051](https://github.com/znat/parrotflow/commit/9349051872a6bf795bf1d9717e8a08d2daa0c6fa))
* the screen read runs until 0.5 s after the hotkey is released, and the transcript waits for it ([2c54a3c](https://github.com/znat/parrotflow/commit/2c54a3c3db2b0cb3972b5be3be9d04e82e606dbb))

## [0.17.0](https://github.com/znat/parrotflow/compare/v0.16.0...v0.17.0) (2026-10-06)


### Features

* the launch splash can be closed before its countdown ends ([#348](https://github.com/znat/parrotflow/issues/348)) ([81823a4](https://github.com/znat/parrotflow/commit/81823a405811dc4eaffb46892cd3ba2e7306d545))
* the launch splash counts down and offers the skill ([#346](https://github.com/znat/parrotflow/issues/346)) ([decb1f5](https://github.com/znat/parrotflow/commit/decb1f539e74e81214e9e2630e4fc82a2e4a638a))


### Fixes

* a rewrite reads a Chromium selection with its paragraph breaks ([#351](https://github.com/znat/parrotflow/issues/351)) ([5eb5253](https://github.com/znat/parrotflow/commit/5eb525347df291ac2192fed45f87ed442a444d3f))
* a rewrite replaces a selection that spans paragraphs in Chromium apps ([#349](https://github.com/znat/parrotflow/issues/349)) ([f0104f8](https://github.com/znat/parrotflow/commit/f0104f898f978d98732e5bb437a87b6063bc54fa))
* a spoken request to the open panel is read as an edit to make ([#350](https://github.com/znat/parrotflow/issues/350)) ([0a80a07](https://github.com/znat/parrotflow/commit/0a80a07c90637c25f0305ed9457ca5eca6b75dfa))

## [0.16.0](https://github.com/znat/parrotflow/compare/v0.15.0...v0.16.0) (2026-10-04)


### Features

* a dictated word can be spelled the way the screen writes it ([#335](https://github.com/znat/parrotflow/issues/335)) ([84d5e33](https://github.com/znat/parrotflow/commit/84d5e33ada8064836a3b84c52aca47cf9b04e75d))
* an agent skill that customizes ParrotFlow without the repo ([#340](https://github.com/znat/parrotflow/issues/340)) ([7783a72](https://github.com/znat/parrotflow/commit/7783a728a48ce577cc8662cfac3c80a0b4573140))
* the skill scopes rewrites to apps with steps, and offers vocabulary ([#341](https://github.com/znat/parrotflow/issues/341)) ([2a66c04](https://github.com/znat/parrotflow/commit/2a66c04a90803c87915df5bda65aba9437dd9801))
* warn about unknown config keys, and print the config schema ([#339](https://github.com/znat/parrotflow/issues/339)) ([3286fa6](https://github.com/znat/parrotflow/commit/3286fa6759741a8cf8cd070c788af636d516850b))


### Fixes

* a second press edits only once the panel has fully opened ([#342](https://github.com/znat/parrotflow/issues/342)) ([cdf472c](https://github.com/znat/parrotflow/commit/cdf472cc6c0737411a3bd3201d8c47bedf60eb7e))
* the Threads view reads the thread you are replying to ([#336](https://github.com/znat/parrotflow/issues/336)) ([83c4eea](https://github.com/znat/parrotflow/commit/83c4eea60221d990bf070e897f473d83e297cea5))

## [0.15.0](https://github.com/znat/parrotflow/compare/v0.14.0...v0.15.0) (2026-10-01)


### Features

* the context stage reads Slack: place, people, code and sidebar ([#322](https://github.com/znat/parrotflow/issues/322)) ([89dd134](https://github.com/znat/parrotflow/commit/89dd134323f4ee2c592819d898d112ee136bce08))


### Fixes

* dictation lands in Chrome fields, and a copy stays shown until ⌘V ([#334](https://github.com/znat/parrotflow/issues/334)) ([d78e47e](https://github.com/znat/parrotflow/commit/d78e47e4e965b9dc9f76bd586e82a02e1dda2544))
* refresh README demo and make Ollama opt-in ([#331](https://github.com/znat/parrotflow/issues/331)) ([8eedd7c](https://github.com/znat/parrotflow/commit/8eedd7c14a26bf847a9e6163b5566e46b2dda630))

## [0.14.0](https://github.com/znat/parrotflow/compare/v0.13.1...v0.14.0) (2026-09-24)


### Features

* add Context theme preference ([3f60503](https://github.com/znat/parrotflow/commit/3f6050366b53f135ce1f48f4cfc7c9ea35495620))
* extend the Context identity ([ea766b7](https://github.com/znat/parrotflow/commit/ea766b7f6ab3398b00dbeb1e92e1dbae66964b83))
* redesign native onboarding and builder documentation ([c95b496](https://github.com/znat/parrotflow/commit/c95b4967d0d10f75fa5d26317dc3579100fd6467))
* redesign native onboarding, setup, and builder docs ([4e4b200](https://github.com/znat/parrotflow/commit/4e4b2004c439a429f8087d1160098d19082efa2f))
* redesign the context pill ([79b2169](https://github.com/znat/parrotflow/commit/79b2169b45c88ad60cdfb1c0881fb5632aab83b2))
* redesign the Context surfaces and status identity ([786a095](https://github.com/znat/parrotflow/commit/786a095ef7b3e6d68cbba9340f10792377977bb9))


### Fixes

* address onboarding review feedback ([a6c6330](https://github.com/znat/parrotflow/commit/a6c63308c724a00406fe2157bf2908374c7e0767))
* brew can read the cask again ([#326](https://github.com/znat/parrotflow/issues/326)) ([f881125](https://github.com/znat/parrotflow/commit/f881125cfb212519bf0aeca2e9727d27bc03cdd6))
* fold expanded offers into the tab ([1169f56](https://github.com/znat/parrotflow/commit/1169f5628f3a749d8b627bafdc45391118706ca1))
* make listening state unmistakable ([1084246](https://github.com/znat/parrotflow/commit/108424608bd38303325f5674621ea2b04b81e711))
* refine Context action panels ([84acdea](https://github.com/znat/parrotflow/commit/84acdea3c9936da60c61ccf0b4fe4f54eaa7f119))
* show the offer fold in onboarding ([6998cf1](https://github.com/znat/parrotflow/commit/6998cf1857faac98b94d087da7cf55ebee4ebb58))

## [0.13.1](https://github.com/znat/parrotflow/compare/v0.13.0...v0.13.1) (2026-09-18)


### Fixes

* the pill is on screen while you speak, not only after ([#323](https://github.com/znat/parrotflow/issues/323)) ([1d85576](https://github.com/znat/parrotflow/commit/1d8557649790396cc3942790230e6f22a9b2b460))

## [0.13.0](https://github.com/znat/parrotflow/compare/v0.12.1...v0.13.0) (2026-09-17)


### Features

* dictated amounts of money are written with the currency symbol ([#317](https://github.com/znat/parrotflow/issues/317)) ([3c5fa31](https://github.com/znat/parrotflow/commit/3c5fa312d85217ded32acc429d0b8f99121b7ed7))
* more of the full stops a pause put mid-sentence are taken out ([#318](https://github.com/znat/parrotflow/issues/318)) ([60cbbfa](https://github.com/znat/parrotflow/commit/60cbbfab9fcb7d495185bfdd28e0f72036d8a815))
* the shipped transforms live in built-in/ instead of examples/ ([#320](https://github.com/znat/parrotflow/issues/320)) ([5a30fc6](https://github.com/znat/parrotflow/commit/5a30fc6267ffe3ecce1be55d9d7ede27932ecd8b))

## [0.12.1](https://github.com/znat/parrotflow/compare/v0.12.0...v0.12.1) (2026-09-15)


### Fixes

* the release carries MLX's Metal shaders, so 0.12 can be installed ([#315](https://github.com/znat/parrotflow/issues/315)) ([acef6f9](https://github.com/znat/parrotflow/commit/acef6f9438d0fa667e15e9dd34fc4fe3e342f21a))

## [0.12.0](https://github.com/znat/parrotflow/compare/v0.11.0...v0.12.0) (2026-09-15)


### ⚠ BREAKING CHANGES

* the vocabulary stage decides without a model ([#246](https://github.com/znat/parrotflow/issues/246))

### Features

* a correction the other way is a counter-example ([#251](https://github.com/znat/parrotflow/issues/251)) ([57d9fa0](https://github.com/znat/parrotflow/commit/57d9fa06f9675d8ee3be4cad1bed41d7db4a70a6))
* a launch panel says which models are arriving and when you can talk ([#293](https://github.com/znat/parrotflow/issues/293)) ([573d62b](https://github.com/znat/parrotflow/commit/573d62b555df2ef09def7456552a44f141f69aea))
* a name corrected by hand opens the vocabulary panel ([#248](https://github.com/znat/parrotflow/issues/248)) ([1256bb8](https://github.com/znat/parrotflow/commit/1256bb80a20666eae5a4afd99c603baebd22f1a6))
* a name is found by how it sounds, and the free gate decides the easy ones ([#234](https://github.com/znat/parrotflow/issues/234)) ([673ea9e](https://github.com/znat/parrotflow/commit/673ea9e81375b311ab2327545aaa031df4c09d8e))
* a name is only written where the sentence says it belongs ([#245](https://github.com/znat/parrotflow/issues/245)) ([7398a15](https://github.com/znat/parrotflow/commit/7398a15b901291dfa4190d5c7aad363c481234dd))
* a name the app cannot settle is asked before it is typed ([#300](https://github.com/znat/parrotflow/issues/300)) ([5b4bd32](https://github.com/znat/parrotflow/commit/5b4bd32038f45b6d860060fd1b0831f17ce7e873))
* a pause no longer cuts a sentence in two ([#230](https://github.com/znat/parrotflow/issues/230)) ([6574676](https://github.com/znat/parrotflow/commit/6574676700da1dd9b4392d64193f97d5c4988265))
* a pause that cuts a French sentence in two is repaired ([#304](https://github.com/znat/parrotflow/issues/304)) ([ae7f83b](https://github.com/znat/parrotflow/commit/ae7f83b695b23c9c59e5ee7883eb930559de0320))
* a priority list of microphones, set from the menu bar ([#284](https://github.com/znat/parrotflow/issues/284)) ([e3b148d](https://github.com/znat/parrotflow/commit/e3b148dff194eb21a76aa3a9a52a0f643b9a5d40))
* a shorter default config, and the two fixed passes leave the pipeline ([#306](https://github.com/znat/parrotflow/issues/306)) ([0e88dc6](https://github.com/znat/parrotflow/commit/0e88dc68a41c4e96d9b0f6533e0c4d844feff23c))
* a term is refused where it looks more like its counter-examples ([#252](https://github.com/znat/parrotflow/issues/252)) ([d0ccccf](https://github.com/znat/parrotflow/commit/d0ccccfb02dd652ed391027fe2197d6ff271ecce))
* a term learns where it belongs from its own corrections ([#244](https://github.com/znat/parrotflow/issues/244)) ([5fce520](https://github.com/znat/parrotflow/commit/5fce520bac19bff0d0962f58d5bebfcacb6cabd1))
* a term the sentence refuses is written back in lowercase ([#283](https://github.com/znat/parrotflow/issues/283)) ([460b7cd](https://github.com/znat/parrotflow/commit/460b7cd55e8ec09ca272f95d4ee8d57fd4f023bd))
* a term's portrait starts from its first use and its first counter-example ([#282](https://github.com/znat/parrotflow/issues/282)) ([d2e1534](https://github.com/znat/parrotflow/commit/d2e15347d45bea9bf15207509f250c23fece0634))
* dictated dates and numbers are written as digits, in English and French ([#303](https://github.com/znat/parrotflow/issues/303)) ([a75e6a3](https://github.com/znat/parrotflow/commit/a75e6a31a80b28219fabe161648b5926f7e32263))
* false starts and empty markers are taken out of a dictation ([#305](https://github.com/znat/parrotflow/issues/305)) ([737ef6c](https://github.com/znat/parrotflow/commit/737ef6cff9bbb68bedb4d0631c3aed6f4ca548ff))
* hand edits are kept, and the popup opens only on names ([#259](https://github.com/znat/parrotflow/issues/259)) ([9582266](https://github.com/znat/parrotflow/commit/9582266e78a1d1bfc8a0c3792b29e3233e358017))
* names are matched by sound in French, and English asks the slow ear less ([#311](https://github.com/znat/parrotflow/issues/311)) ([cd0949f](https://github.com/znat/parrotflow/commit/cd0949fe2d5de96cf9fe0cb39e0004828833a35b))
* names that share a sound each get their own portrait ([#301](https://github.com/znat/parrotflow/issues/301)) ([ef1b01c](https://github.com/znat/parrotflow/commit/ef1b01c2e562bb27d77cb1ab34ed374f41f4a7af))
* notice when one word of a dictation is changed by hand ([#247](https://github.com/znat/parrotflow/issues/247)) ([c8ae4c7](https://github.com/znat/parrotflow/commit/c8ae4c73f6ce6aa02ee29aa01dbd619ef8c5f3ba))
* one timeline per dictation, and a way to read it ([#308](https://github.com/znat/parrotflow/issues/308)) ([b9aaa74](https://github.com/znat/parrotflow/commit/b9aaa74c42ac475acca2c4c092069cbaf0d97e68))
* readings repair false sentence breaks, and the vocabulary gate reads French ([#281](https://github.com/znat/parrotflow/issues/281)) ([73b4a36](https://github.com/znat/parrotflow/commit/73b4a369fb1b5e1a1e55121591510e422fa008da))
* setup ends on two screens, and the parsing Python installs itself ([#309](https://github.com/znat/parrotflow/issues/309)) ([4de83a5](https://github.com/znat/parrotflow/commit/4de83a5c4233353d6e614ddf8a52e15818da006f))
* Slack mentions ships, and a transform can say what to do when it cannot run ([#313](https://github.com/znat/parrotflow/issues/313)) ([5a30cc0](https://github.com/znat/parrotflow/commit/5a30cc045efd25659d6e5fede22f3cfa902bfb3d))
* tap the hotkey to edit what you just said, or what you have selected ([#220](https://github.com/znat/parrotflow/issues/220)) ([704589d](https://github.com/znat/parrotflow/commit/704589df3499e5510917932fdcb222affbd12081))
* the dictation HUD hangs off the words it is about ([#224](https://github.com/znat/parrotflow/issues/224)) ([03956bd](https://github.com/znat/parrotflow/commit/03956bdf441c8708392c483b2d33a392c3378720))
* the listening pill wears the ring and its light ([#295](https://github.com/znat/parrotflow/issues/295)) ([c2a481d](https://github.com/znat/parrotflow/commit/c2a481d7d94935b57327347795dd73298114f070))
* the pill asks whether to learn a word you corrected ([#289](https://github.com/znat/parrotflow/issues/289)) ([a4f3dd4](https://github.com/znat/parrotflow/commit/a4f3dd4133dcd947747dc5044c28ce4c5bd87ab5))
* the pill asks which word you meant ([#299](https://github.com/znat/parrotflow/issues/299)) ([b1a1628](https://github.com/znat/parrotflow/commit/b1a16284fde16c5f560400fb8a1c4c740c54bf82))
* the sentence decides whether a name can go where a word stands ([#229](https://github.com/znat/parrotflow/issues/229)) ([a0c1f2f](https://github.com/znat/parrotflow/commit/a0c1f2f5a7195363cdd5cb93dd323dfa64efb735))
* the sentence model arrives on the first English dictation ([#225](https://github.com/znat/parrotflow/issues/225)) ([d3efed8](https://github.com/znat/parrotflow/commit/d3efed8218930a123f58756b9e7b7bc3bf4f59c0))
* the sentence model says whether a period is real ([#227](https://github.com/znat/parrotflow/issues/227)) ([76ab662](https://github.com/znat/parrotflow/commit/76ab662a3bdf8490970e13da6f5fe3ade2b1bbd0))
* the setup window is one screen that names every model it downloads ([#278](https://github.com/znat/parrotflow/issues/278)) ([4d4f891](https://github.com/znat/parrotflow/commit/4d4f89167f72b6e842aab76ed2f17a842f428715))
* the setup window plays a tour while the models download ([#310](https://github.com/znat/parrotflow/issues/310)) ([7233990](https://github.com/znat/parrotflow/commit/72339905c5adfa195001106502eeb965195137bc))
* the slot says whether a name belongs where it was heard ([#243](https://github.com/znat/parrotflow/issues/243)) ([49f8696](https://github.com/znat/parrotflow/commit/49f8696abcf71bfe7826244d280e1f477f554303))
* the start chime waits until the microphone is sending ([483bed8](https://github.com/znat/parrotflow/commit/483bed81f26470158ead6968008be6f9b09d2cad))
* the tour dims round what it shows, a new hero, and GPL-3.0 ([#312](https://github.com/znat/parrotflow/issues/312)) ([1baeca9](https://github.com/znat/parrotflow/commit/1baeca99b56d467b807e8ae14c5ee304013f2e9b))
* the vocabulary stage decides without a model ([#246](https://github.com/znat/parrotflow/issues/246)) ([1852471](https://github.com/znat/parrotflow/commit/1852471781aba8f9f90bd6ff679cd378ae037971))
* two ears for one name, and the one that needs no install is the default ([#235](https://github.com/znat/parrotflow/issues/235)) ([161fc20](https://github.com/znat/parrotflow/commit/161fc206c9541204ed07c2694052875fc122db16))


### Fixes

* `review: false` stops the model and nothing else ([#237](https://github.com/znat/parrotflow/issues/237)) ([8510797](https://github.com/znat/parrotflow/commit/8510797738ea6acd8c558d6e71241088bce0f392))
* a capital at the start of a sentence is not a name ([#253](https://github.com/znat/parrotflow/issues/253)) ([b49df60](https://github.com/znat/parrotflow/commit/b49df60bff7e65e87de394084df58a126f39616c))
* a contraction is not a name to overwrite ([#233](https://github.com/znat/parrotflow/issues/233)) ([954513d](https://github.com/znat/parrotflow/commit/954513dcbea33bd87040c895cddfd24a15890d94))
* a correction rebuilds the term's portrait, not the next dictation ([#257](https://github.com/znat/parrotflow/issues/257)) ([eb7088f](https://github.com/znat/parrotflow/commit/eb7088f2c4ccb1e3aab0f50966958cc734e0c022))
* a dictation no longer ends with words nobody said ([#272](https://github.com/znat/parrotflow/issues/272)) ([68774e0](https://github.com/znat/parrotflow/commit/68774e015f0cd8af2cb4a5f7fdccf31a50eafa79))
* a grammar edit is not a vocabulary rule ([#294](https://github.com/znat/parrotflow/issues/294)) ([b011897](https://github.com/znat/parrotflow/commit/b011897cdcbf912509c32648adb8aba72cd2e683))
* a name is not written over the spelling it was corrected from ([#290](https://github.com/znat/parrotflow/issues/290)) ([c262008](https://github.com/znat/parrotflow/commit/c262008bc409f3410adc3fdbc43b32db7b0961c7))
* a press that did nothing now works, or says why ([#288](https://github.com/znat/parrotflow/issues/288)) ([75cea2f](https://github.com/znat/parrotflow/commit/75cea2ffa1998dfe3147aee5f7a78b7df932ce48))
* a word added beside another is not a correction of it ([#254](https://github.com/znat/parrotflow/issues/254)) ([53a8739](https://github.com/znat/parrotflow/commit/53a87391b1721b11956996895617f7164cf590f4))
* a word with a possessive is no longer overwritten without asking ([#223](https://github.com/znat/parrotflow/issues/223)) ([e68b1d8](https://github.com/znat/parrotflow/commit/e68b1d8a7f4c38f691c644c654226080f0c898cb))
* an ordinary first name is no longer overwritten without asking ([#222](https://github.com/znat/parrotflow/issues/222)) ([adf529f](https://github.com/znat/parrotflow/commit/adf529f44577f8407f87c2d0dadbef348d5d6ecb))
* long dictations no longer lose words after a pause or at the 13s window seam ([#307](https://github.com/znat/parrotflow/issues/307)) ([066ddfe](https://github.com/znat/parrotflow/commit/066ddfe5b85642c55acaa0aedef4531871d69d21))
* **pill:** open where the words are, not at the bottom of the screen ([#217](https://github.com/znat/parrotflow/issues/217)) ([f0eebee](https://github.com/znat/parrotflow/commit/f0eebee8644407ec4365ff570760b11c042db3e1))
* the in-place check no longer leaks or kills windows it didn't open ([#221](https://github.com/znat/parrotflow/issues/221)) ([3ab201f](https://github.com/znat/parrotflow/commit/3ab201f5c8f7831cecb38cc02ea1d7399e3a6e08))
* the learn pill shows a window, not the whole dictation ([#292](https://github.com/znat/parrotflow/issues/292)) ([58df23b](https://github.com/znat/parrotflow/commit/58df23ba41434acc7a3a73efdc382ba7a74ff6a9))
* the rank rule goes, it was wrong more often than right ([#241](https://github.com/znat/parrotflow/issues/241)) ([955c072](https://github.com/znat/parrotflow/commit/955c072045313d37942ccb3d52f2e60b26a6dada))
* the recorder captures through the device the menu names ([#297](https://github.com/znat/parrotflow/issues/297)) ([f8aaccc](https://github.com/znat/parrotflow/commit/f8aaccc3a91ef88431b235fa058fd0ba7218565e))
* typing after a dictation is not a correction of the last word ([#287](https://github.com/znat/parrotflow/issues/287)) ([87e7025](https://github.com/znat/parrotflow/commit/87e7025e0a22c1ce1dcc789c30aa5fad09e60157))


### Performance

* speech downloads first, the other three follow ([#250](https://github.com/znat/parrotflow/issues/250)) ([64b0890](https://github.com/znat/parrotflow/commit/64b0890a21adcbd1d7954e3a543897e543c030a5))
* the sound model's answers are kept between launches ([#255](https://github.com/znat/parrotflow/issues/255)) ([ed542d1](https://github.com/znat/parrotflow/commit/ed542d122c4c11f7fd765a0bc79a4ab2a6918fee))
* the tokenizer is parsed once per process ([#228](https://github.com/znat/parrotflow/issues/228)) ([87d2f9d](https://github.com/znat/parrotflow/commit/87d2f9d128b64275ff90ec420f95e554f1c9fbd5))

## [0.11.0](https://github.com/znat/parrotflow/compare/v0.10.0...v0.11.0) (2026-08-26)


### Features

* the pill shows the speech model downloading, with the percentage ([#206](https://github.com/znat/parrotflow/issues/206)) ([877090e](https://github.com/znat/parrotflow/commit/877090e409ea239dbdd78a141208d624ca6ea929))


### Fixes

* the pill no longer goes blank while a second dictation is running ([#210](https://github.com/znat/parrotflow/issues/210)) ([f89fea8](https://github.com/znat/parrotflow/commit/f89fea8acb371b3c908e05bd76379be6d9afdb79)), closes [#209](https://github.com/znat/parrotflow/issues/209)


### Performance

* the pill arrives when the microphone opens, not 180 ms later ([#207](https://github.com/znat/parrotflow/issues/207)) ([6184786](https://github.com/znat/parrotflow/commit/6184786625f586b66ae6e26d42c3b2900b3a6249))

## [0.10.0](https://github.com/znat/parrotflow/compare/v0.9.0...v0.10.0) (2026-08-26)


### ⚠ BREAKING CHANGES

* the signing identity changes, so everyone on v0.9.0 or earlier grants Microphone and Accessibility once more. The updater in those builds refuses the first notarized release rather than swapping the identity and leaving the app with no microphone. Those users re-run the install line or install with brew.
* one pipeline, and pipelines: is refused ([#202](https://github.com/znat/parrotflow/issues/202))

### Features

* a dictation keeps its bullets, bold and links when the app takes them ([#196](https://github.com/znat/parrotflow/issues/196)) ([bffbc87](https://github.com/znat/parrotflow/commit/bffbc879c2cc3e1cee2014c671968b0e159b99a0))
* one pipeline, and pipelines: is refused ([#202](https://github.com/znat/parrotflow/issues/202)) ([5b03475](https://github.com/znat/parrotflow/commit/5b03475f47fee98a9cc9275faa293c777fb7e7ae))
* releases are notarized, and there is a Homebrew cask ([#205](https://github.com/znat/parrotflow/issues/205)) ([763fffb](https://github.com/znat/parrotflow/commit/763fffbc5382c41b3addcd79c3d0405ff5fe024b))
* report a bug from the menu, with the config and the log already in it ([#193](https://github.com/znat/parrotflow/issues/193)) ([1f970b7](https://github.com/znat/parrotflow/commit/1f970b798c556a5228661bdf0c05e22de32fedac))
* say "PR one two three" and get a link you can click ([#201](https://github.com/znat/parrotflow/issues/201)) ([006acac](https://github.com/znat/parrotflow/commit/006acac0da7c938b2cc24976bdd017e7db5ad04a))
* the pill is smaller and its chimes are quieter ([#203](https://github.com/znat/parrotflow/issues/203)) ([e233609](https://github.com/znat/parrotflow/commit/e2336093da537a2dda3c927205c4063c85359d82))


### Fixes

* a bare-modifier hotkey ignores a press that belongs to a shortcut ([#194](https://github.com/znat/parrotflow/issues/194)) ([040de86](https://github.com/znat/parrotflow/commit/040de86512a07d09f724d0d19cb07d4869d2e15a))


### Performance

* the hidden pill stops redrawing, the settle loop stops re-folding ([#190](https://github.com/znat/parrotflow/issues/190)) ([363cc79](https://github.com/znat/parrotflow/commit/363cc795d701cdaf60eca59eb59a073d23f06ea7))

## [0.9.0](https://github.com/znat/parrotflow/compare/v0.8.0...v0.9.0) (2026-08-20)


### Features

* a self-correction prompt tuned against real dictation ([#178](https://github.com/znat/parrotflow/issues/178)) ([012ff7d](https://github.com/znat/parrotflow/commit/012ff7d4f976eb92eb47ee2b78629a54a6ac569e))


### Fixes

* an offered rewrite lands in the field, or on the clipboard ([#171](https://github.com/znat/parrotflow/issues/171)) ([bfdd747](https://github.com/znat/parrotflow/commit/bfdd7471d7200072e6db0e32a95e4a1751a87c67))
* say on screen when an offered transform changes nothing ([#176](https://github.com/znat/parrotflow/issues/176)) ([558f04e](https://github.com/znat/parrotflow/commit/558f04e9899709c9d65d1e32d7735c542f71fa53))
* the caret walk checks the characters, not the numbers naming them ([#173](https://github.com/znat/parrotflow/issues/173)) ([3ac8147](https://github.com/znat/parrotflow/commit/3ac8147b4e783a5c6c32bad2ca21048a5811ca52))
* the offer opens to its full width, with every chip inside the pill ([#179](https://github.com/znat/parrotflow/issues/179)) ([3a8a849](https://github.com/znat/parrotflow/commit/3a8a849105719972673aac752c56f369864ff308))

## [0.8.0](https://github.com/znat/parrotflow/compare/v0.7.0...v0.8.0) (2026-08-20)


### ⚠ BREAKING CHANGES

* every model in one place, and names are one stage ([#156](https://github.com/znat/parrotflow/issues/156))

### Features

* a command path may share a script under transforms/, and examples install as one tree ([#157](https://github.com/znat/parrotflow/issues/157)) ([01c03d2](https://github.com/znat/parrotflow/commit/01c03d2fa87f5c99d5e3dd8e8bf774390e9f73ed))
* a second decode, run beside the first, gets the skipped words back ([#163](https://github.com/znat/parrotflow/issues/163)) ([6606a32](https://github.com/znat/parrotflow/commit/6606a320d0e8f00f8e91bd2c7d078825b0271a26))
* ask for a missing or rejected API key when the model is used ([#166](https://github.com/znat/parrotflow/issues/166)) ([2b67ead](https://github.com/znat/parrotflow/commit/2b67eadef9b4b7b453d962e06fe59bfb124f9f73))
* **config:** name models, pick one per prompt, and keep the key in the keychain ([#153](https://github.com/znat/parrotflow/issues/153)) ([02862c3](https://github.com/znat/parrotflow/commit/02862c3ccf7430597011ef55538247e98f825ffa))
* every model in one place, and names are one stage ([#156](https://github.com/znat/parrotflow/issues/156)) ([82fd06f](https://github.com/znat/parrotflow/commit/82fd06fe9265d605a29f981faacfa287cab375ab))
* the log shows the caret and the text either side of it ([#159](https://github.com/znat/parrotflow/issues/159)) ([60b99c3](https://github.com/znat/parrotflow/commit/60b99c32e1c0eee305694e19707e10a1a024dd4b))
* the offer holds at full strength before it fades, and its keys shimmer ([#162](https://github.com/znat/parrotflow/issues/162)) ([e352e69](https://github.com/znat/parrotflow/commit/e352e6968871f7d799589a713c626be8544f3908))
* the repetitions transform brings its own scorer ([#160](https://github.com/znat/parrotflow/issues/160)) ([ae7f080](https://github.com/znat/parrotflow/commit/ae7f0803aeb5b852f0fe334ada7544f4956781fa))
* the update offer draws its notes, and a dev build stops trying to install one ([#155](https://github.com/znat/parrotflow/issues/155)) ([869049a](https://github.com/znat/parrotflow/commit/869049afbd673b3cf995d114e4760d06d83ab95d))
* vocabulary judge — annotate {terms} with each term's kind ([#167](https://github.com/znat/parrotflow/issues/167)) ([81df169](https://github.com/znat/parrotflow/commit/81df169ef05e58d0f726b3d7fa7ba0b6d7f7e42c))


### Fixes

* a dictation the decoder returned nothing for is decoded again ([#158](https://github.com/znat/parrotflow/issues/158)) ([0edf9fc](https://github.com/znat/parrotflow/commit/0edf9fc62d308c37044bf9f342bb459b6a6d6a97))
* the prune reports what it did, not what it meant to do ([#161](https://github.com/znat/parrotflow/issues/161)) ([bc7ec35](https://github.com/znat/parrotflow/commit/bc7ec35dd727744e1251340cc1b77d0fdbb7be59))

## [0.7.0](https://github.com/znat/parrotflow/compare/v0.6.0...v0.7.0) (2026-08-19)


### Features

* a spelling lesson keeps the word it is teaching ([#143](https://github.com/znat/parrotflow/issues/143)) ([7e19a7e](https://github.com/znat/parrotflow/commit/7e19a7e74d6e56c153912b3f53890b2501854d49))
* a table says what it wrote, and join fits a clip to the box ([#148](https://github.com/znat/parrotflow/issues/148)) ([461ea43](https://github.com/znat/parrotflow/commit/461ea4332725a905f294cfb358b0657b8268fed8))
* code_identifiers publishes the identifiers it wrote ([#146](https://github.com/znat/parrotflow/issues/146)) ([649b08c](https://github.com/znat/parrotflow/commit/649b08c7962f405f72aeaec25c9bf96e514cb8d6))
* name the word lists once, and let dotted hear dash and slash ([#149](https://github.com/znat/parrotflow/issues/149)) ([aadf036](https://github.com/znat/parrotflow/commit/aadf036a1bc8451132159a9566313caabc391f64))
* play Morse instead of Glass for the completion chime ([#139](https://github.com/znat/parrotflow/issues/139)) ([982bc07](https://github.com/znat/parrotflow/commit/982bc071ebdddd60d7be284930f63028390a1ea3))
* punctuation gains brackets, semicolon, ellipsis and French ([#150](https://github.com/znat/parrotflow/issues/150)) ([dbf028c](https://github.com/znat/parrotflow/commit/dbf028c951d88f914f4cd910af668848b7526e6b))
* read the input box, tag the words, and hand a transform the whole run ([#147](https://github.com/znat/parrotflow/issues/147)) ([f079683](https://github.com/znat/parrotflow/commit/f0796833ac8569b2d31350a4fc9bf4db28e3bafb))
* surface update alert automatically, check hourly, and drop Correct a Word from menu ([#142](https://github.com/znat/parrotflow/issues/142)) ([5cc602b](https://github.com/znat/parrotflow/commit/5cc602bb7ffa82d89c4d6838f7506a19834c4518))
* the offer says when the words may not be your words ([#151](https://github.com/znat/parrotflow/issues/151)) ([e9c8578](https://github.com/znat/parrotflow/commit/e9c857869ef38665f7479cec27a6233f18d080ae))
* the vocabulary panel is a table again, with the rows proposed ([#152](https://github.com/znat/parrotflow/issues/152)) ([e5ea7c4](https://github.com/znat/parrotflow/commit/e5ea7c42f721d4d774c82972b6b6f30dccf384c8))


### Fixes

* a repeat holding "I" is no longer kept as a spelled letter ([#145](https://github.com/znat/parrotflow/issues/145)) ([0dc8153](https://github.com/znat/parrotflow/commit/0dc81535c04b2e55856ac5dfff51259b6db36e1b))
* get past the version-manager shim, and stop trimming what a stage added ([#144](https://github.com/znat/parrotflow/issues/144)) ([a0c5d17](https://github.com/znat/parrotflow/commit/a0c5d17e66056d90dc32a76a841bef7ec9239dda))

## [0.6.0](https://github.com/znat/parrotflow/compare/v0.5.0...v0.6.0) (2026-08-13)


### Features

* the final permissions screen invites you to dictate, live ([#135](https://github.com/znat/parrotflow/issues/135)) ([0dd54fc](https://github.com/znat/parrotflow/commit/0dd54fc6dd062dfa8a3acff5645a01514f4b8efb))
* warm up the transcriber at launch, not on first dictation ([#132](https://github.com/znat/parrotflow/issues/132)) ([28d7676](https://github.com/znat/parrotflow/commit/28d7676a017fa81f7709ac369ebfc3f8d2e2c00a))


### Fixes

* check Input Monitoring before taking the offer's keys ([#136](https://github.com/znat/parrotflow/issues/136)) ([fc86338](https://github.com/znat/parrotflow/commit/fc86338720e3b173a151d4afa21a3600a8f950b7))
* close the launch-time gap in llm.keep_loaded warm-up ([#131](https://github.com/znat/parrotflow/issues/131)) ([317aa5f](https://github.com/znat/parrotflow/commit/317aa5fe1054e3a10d058a2b5295e487a88693cb))
* give config.yaml live-reload 10s before it interrupts you ([#129](https://github.com/znat/parrotflow/issues/129)) ([514dc58](https://github.com/znat/parrotflow/commit/514dc581808392dce267955053f222815a876649))
* seed config.yaml from config.example.yaml, add --warm-models and default Ollama install ([#133](https://github.com/znat/parrotflow/issues/133)) ([8b1b4d9](https://github.com/znat/parrotflow/commit/8b1b4d9c1f776550b7bd68d37e3ae712f2fd052e))

## [0.5.0](https://github.com/znat/parrotflow/compare/v0.4.0...v0.5.0) (2026-08-13)


### Features

* a Bluetooth microphone says so, once ([#115](https://github.com/znat/parrotflow/issues/115)) ([84db292](https://github.com/znat/parrotflow/commit/84db292071713afeb612c5206f1e8ca37ad63e1e))
* a click or a key past the offer's own dismisses it ([#126](https://github.com/znat/parrotflow/issues/126)) ([04aedfe](https://github.com/znat/parrotflow/commit/04aedfec6ebdd68b77d1ad171335c72d36282620))
* a dictation you can stop, and one that will not land in the wrong window ([#51](https://github.com/znat/parrotflow/issues/51)) ([97e7301](https://github.com/znat/parrotflow/commit/97e7301abd173625395a550829b869fd5c741a3f))
* a menu of the things you cannot already do with the hotkey ([#18](https://github.com/znat/parrotflow/issues/18)) ([c1ce1a3](https://github.com/znat/parrotflow/commit/c1ce1a3c57a2e08af7e3b885c0fe80e701e26efc))
* a name may claim two places in a sentence, not six ([#66](https://github.com/znat/parrotflow/issues/66)) ([0aaaf5c](https://github.com/znat/parrotflow/commit/0aaaf5c48d26cabfd791eb649e670df840f14de0))
* a prompt can see what is on your screen ([#50](https://github.com/znat/parrotflow/issues/50)) ([5a76068](https://github.com/znat/parrotflow/commit/5a7606850c82777a5def6ef9664a5431ee56889a))
* a rendering is a sound, not only a spelling ([#65](https://github.com/znat/parrotflow/issues/65)) ([01a9d66](https://github.com/znat/parrotflow/commit/01a9d66a40090004b608d0c755272a1ac5c0de35))
* a stage can tell the next one what it just did ([#48](https://github.com/znat/parrotflow/issues/48)) ([0501f44](https://github.com/znat/parrotflow/commit/0501f44312615812da44d4fc392dfe2e8913d85a))
* a stage that undoes corrections the speaker did not mean ([#55](https://github.com/znat/parrotflow/issues/55)) ([0d4bb60](https://github.com/znat/parrotflow/commit/0d4bb60f195a8ce66a33e2cb5ed6f0c5639b7801))
* a transform can be a program of your own ([#23](https://github.com/znat/parrotflow/issues/23)) ([ff21615](https://github.com/znat/parrotflow/commit/ff21615689cbab25795c5b54a58c9fb951232a1a))
* a transform can say what it is doing while it does it ([#24](https://github.com/znat/parrotflow/issues/24)) ([4fdc1c2](https://github.com/znat/parrotflow/commit/4fdc1c24c50541879d87d9c58d40c8a447fdf472))
* a transform is a folder, and it brings its own things with it ([#41](https://github.com/znat/parrotflow/issues/41)) ([2f58b7a](https://github.com/znat/parrotflow/commit/2f58b7ac9d34baf5468f3392c838077de80d82fc))
* a vocabulary that is learnt rather than written ([#52](https://github.com/znat/parrotflow/issues/52)) ([8410962](https://github.com/znat/parrotflow/commit/8410962e3014883ba7820def16f3f3c5705890fc))
* dictation reaches the apps that answer nothing ([#118](https://github.com/znat/parrotflow/issues/118)) ([9d6762d](https://github.com/znat/parrotflow/commit/9d6762d4ac5f6984ac112154ab5a5e7ea5c7704a))
* keep what the decoder knew, not just what it said ([#37](https://github.com/znat/parrotflow/issues/37)) ([5821568](https://github.com/znat/parrotflow/commit/5821568e5334cc436322d28cbfa22d5419ca2696))
* let a correction be asked for inside a dictation ([#19](https://github.com/znat/parrotflow/issues/19)) ([929192a](https://github.com/znat/parrotflow/commit/929192a1bd28d7482f6ceae3182fd1282840098b))
* make text and audio logging configurable, audio off by default ([#121](https://github.com/znat/parrotflow/issues/121)) ([28149e3](https://github.com/znat/parrotflow/commit/28149e343f5067124eb75ddb1d0c4a0c2d1a2d1e))
* measure whether the acoustic score block carries any signal ([#73](https://github.com/znat/parrotflow/issues/73)) ([78d7ba2](https://github.com/znat/parrotflow/commit/78d7ba2eb924fe7eefa2390a28295bffddeb109f))
* one pill for the whole dictation, and an offer to fix it ([#58](https://github.com/znat/parrotflow/issues/58)) ([841c829](https://github.com/znat/parrotflow/commit/841c829beec47cdac77d32024fe4e0903c6b6e08))
* say "undo" and the last substitution goes back ([#39](https://github.com/znat/parrotflow/issues/39)) ([8ab4f88](https://github.com/znat/parrotflow/commit/8ab4f884a756fdc5147ddb01056ae041198f171e))
* seed example transforms from the repo; add punctuation and repetitions ([#128](https://github.com/znat/parrotflow/issues/128)) ([fb7e05c](https://github.com/znat/parrotflow/commit/fb7e05cb60b8254fac48e2d265f2cead49d82d68))
* settings is one row with two doors, and both open in your editor ([#46](https://github.com/znat/parrotflow/issues/46)) ([addf91b](https://github.com/znat/parrotflow/commit/addf91b85b4a1c1453474f57e5aa180f9a269027))
* the app has a face, and the menu bar a bird that follows the light ([#36](https://github.com/znat/parrotflow/issues/36)) ([cb7797a](https://github.com/znat/parrotflow/commit/cb7797adca3abe36f9fa298eb6f2c230b8fc1a46))
* the correction panel is the sentence you said, edited in place ([#117](https://github.com/znat/parrotflow/issues/117)) ([ebbba61](https://github.com/znat/parrotflow/commit/ebbba6180eeaaeabb57b82e2c355d3c33c579c45))
* the harness that scores a rewrite ships with the app ([#44](https://github.com/znat/parrotflow/issues/44)) ([4a45452](https://github.com/znat/parrotflow/commit/4a4545296521487343c15756e683301cc6e73904))
* the menu opens the config folder, not one folder inside it ([#103](https://github.com/znat/parrotflow/issues/103)) ([967f771](https://github.com/znat/parrotflow/commit/967f7714fd970a0754fcbbc64b3e3477ed3c834a))
* the menu says which microphone the next press will use ([#34](https://github.com/znat/parrotflow/issues/34)) ([c2880f5](https://github.com/znat/parrotflow/commit/c2880f5923da74e596ac9190f1ec74669f90dd5c))
* the mic stays open a moment after you let go ([#25](https://github.com/znat/parrotflow/issues/25)) ([cab9fb5](https://github.com/znat/parrotflow/commit/cab9fb584037e079141786eab98c777c970276ff))
* the name judge takes one verdict per substitution ([#102](https://github.com/znat/parrotflow/issues/102)) ([c509721](https://github.com/znat/parrotflow/commit/c5097214cdb539554b0b6b099b9152b6a616bea0))
* the offer fades rather than vanishing ([#111](https://github.com/znat/parrotflow/issues/111)) ([c50fd44](https://github.com/znat/parrotflow/commit/c50fd44af9fd261ba41029fa66a5ec2b1745be0e))
* the offer follows every dictation, and a command rewrites in place ([#113](https://github.com/znat/parrotflow/issues/113)) ([06b25ad](https://github.com/znat/parrotflow/commit/06b25ad44f8cb36f95b92685fc79090ede178069))
* the offer names commands, and you can click them ([#109](https://github.com/znat/parrotflow/issues/109)) ([d9b68ee](https://github.com/znat/parrotflow/commit/d9b68ee60bb0ea0eb5cbb94a11a0fec90aea0f8e))
* the offer takes its own keys ([#110](https://github.com/znat/parrotflow/issues/110)) ([3634d2b](https://github.com/znat/parrotflow/commit/3634d2b1bad1b84edb502823a35739361a9b4dcb))
* the pill finds the words in an app that has no caret ([#107](https://github.com/znat/parrotflow/issues/107)) ([051b489](https://github.com/znat/parrotflow/commit/051b4894134b1d4d2aca82889e581b97a537fae6))
* the pill opens where the words will land ([#106](https://github.com/znat/parrotflow/issues/106)) ([557d53f](https://github.com/znat/parrotflow/commit/557d53fabc67fbe548b28f8e6c67f09f36705f69))
* the pill shows which app it is about to write into ([#27](https://github.com/znat/parrotflow/issues/27)) ([#29](https://github.com/znat/parrotflow/issues/29)) ([b01f6f7](https://github.com/znat/parrotflow/commit/b01f6f7053337cdb045089ebb02eadd79c745ae4))
* the surfaces are glass, and they throw light ([#59](https://github.com/znat/parrotflow/issues/59)) ([bbfd049](https://github.com/znat/parrotflow/commit/bbfd04913d832500aefd7d4787ae8c8a994b6c4f))
* the surfaces go near-black, and the plumage comes down a step ([#108](https://github.com/znat/parrotflow/issues/108)) ([bbfa3ac](https://github.com/znat/parrotflow/commit/bbfa3ac49ac3ce051fc2d3a9c22cdf699feae725))
* the vocabulary proposes, and a native judge decides ([#63](https://github.com/znat/parrotflow/issues/63)) ([62e5bcc](https://github.com/znat/parrotflow/commit/62e5bccd6e7f9f2a29df0d2cea20e367e4cce1f7))
* the words go to the clipboard when there is nowhere to type them ([#31](https://github.com/znat/parrotflow/issues/31)) ([9079fd3](https://github.com/znat/parrotflow/commit/9079fd3956e0507c761c7a679e8d91005bcd5428))
* two corrections in one breath, or describe the change instead of spelling it ([#21](https://github.com/znat/parrotflow/issues/21)) ([5df2534](https://github.com/znat/parrotflow/commit/5df253437d4f5181368fc48ab495db2ae8c872af))
* two skills for building and calibrating a vocabulary ([#57](https://github.com/znat/parrotflow/issues/57)) ([f826c02](https://github.com/znat/parrotflow/commit/f826c0287dbb450a3c0dfc127eef0d7a7573f5a1))
* two thresholds, so offering and writing stop sharing a number ([#64](https://github.com/znat/parrotflow/issues/64)) ([d904cf7](https://github.com/znat/parrotflow/commit/d904cf7028239dbcbb4f3a876c93abdfb80f744a))
* writing prompts, and a permissions walk that explains itself ([#30](https://github.com/znat/parrotflow/issues/30)) ([aa136e4](https://github.com/znat/parrotflow/commit/aa136e4c4ef0f62b7b398a89187c136ca8ef0430))


### Fixes

* a correction that landed is no longer undone by the check behind it ([#105](https://github.com/znat/parrotflow/issues/105)) ([f97436e](https://github.com/znat/parrotflow/commit/f97436edc301e3df2eb5d89f5ef5c865e2eda7ae))
* a dictation that is still working says so on screen ([#35](https://github.com/znat/parrotflow/issues/35)) ([83534be](https://github.com/znat/parrotflow/commit/83534bea5dddc3addcc2c6d297963f5695bb8672))
* a long pause no longer takes the end of the clip with it ([#47](https://github.com/znat/parrotflow/issues/47)) ([1c7e081](https://github.com/znat/parrotflow/commit/1c7e08107ca9b6f2a57f033fa875b4594a26d2f8))
* a microphone that changes no longer records silence in the dark ([#104](https://github.com/znat/parrotflow/issues/104)) ([8d6bad9](https://github.com/znat/parrotflow/commit/8d6bad9e72ea89d148c52db7b25c0e8d2b4e75f2)), closes [#95](https://github.com/znat/parrotflow/issues/95)
* a microphone that changes takes neither the hotkey nor the app with it ([#124](https://github.com/znat/parrotflow/issues/124)) ([a801897](https://github.com/znat/parrotflow/commit/a801897fc380f44296128c5d54e518bd3507a9d5)), closes [#123](https://github.com/znat/parrotflow/issues/123)
* a possessive survives the substitution that spells the name ([#88](https://github.com/znat/parrotflow/issues/88)) ([c2cb15c](https://github.com/znat/parrotflow/commit/c2cb15c564500d6d10e8c86533dd8bdf0d29806e))
* a substitution replaces the words instead of landing after them ([#38](https://github.com/znat/parrotflow/issues/38)) ([1e0f5f3](https://github.com/znat/parrotflow/commit/1e0f5f32d0a9e63cb0f2735e15a9450ce18df778))
* a transform you can run is a transform you can ask for ([#45](https://github.com/znat/parrotflow/issues/45)) ([78db4f5](https://github.com/znat/parrotflow/commit/78db4f5745d0f6b3cd75814bfc9a322a982a8c29))
* an email ends where the speaker stopped, never on a name they did not say ([#33](https://github.com/znat/parrotflow/issues/33)) ([c21283e](https://github.com/znat/parrotflow/commit/c21283eac9b2216d83fc94bb24a1fb6838e9ca30))
* dictations that lose their ending, and a microphone that takes the hotkey with it ([#32](https://github.com/znat/parrotflow/issues/32)) ([13be319](https://github.com/znat/parrotflow/commit/13be319071c3fa7e9fb73706daec167588636919))
* F12 was measurement noise — one audio path, and a checksum at the seam ([#61](https://github.com/znat/parrotflow/issues/61)) ([fbc4069](https://github.com/znat/parrotflow/commit/fbc4069cad562601ee023b79621436fea870f5d0))
* stop a sentence about a parrot from being taken as a command ([#22](https://github.com/znat/parrotflow/issues/22)) ([c2168b3](https://github.com/znat/parrotflow/commit/c2168b3c72cb0bb697605655bd1640d8d09169a2))
* the judge counts a term's rules together, not one at a time ([#89](https://github.com/znat/parrotflow/issues/89)) ([ba75a81](https://github.com/znat/parrotflow/commit/ba75a8120be8ed6c10852ee7740a81df7a271f75))
* the judge harness says what it needs instead of raising ([#54](https://github.com/znat/parrotflow/issues/54)) ([0a2258d](https://github.com/znat/parrotflow/commit/0a2258d7752b33baea5d480184f55731dd149681))
* the judge takes the pre-rules transcript from replacements ([#86](https://github.com/znat/parrotflow/issues/86)) ([3ac1894](https://github.com/znat/parrotflow/commit/3ac1894d43e862d0343fce517cb7f44b21f23bb7))
* the span harness stops racing its own fixture ([#40](https://github.com/znat/parrotflow/issues/40)) ([ed93043](https://github.com/znat/parrotflow/commit/ed93043a6009b6eec8f3bdedd33e40789279ebe9))

## [0.4.0](https://github.com/znat/parrotflow/compare/v0.3.0...v0.4.0) (2026-08-02)


### Features

* capture groups, named transforms, and dotted paths by app ([#9](https://github.com/znat/parrotflow/issues/9)) ([f744c01](https://github.com/znat/parrotflow/commit/f744c01bce2cc404569c7fab9dd5d82e18386624))
* gate a pipeline stage by the app you dictated into ([#5](https://github.com/znat/parrotflow/issues/5)) ([852afa5](https://github.com/znat/parrotflow/commit/852afa52551dd089a16a946f91426bc9db5a14b9))
* install an update from inside the app ([#15](https://github.com/znat/parrotflow/issues/15)) ([#17](https://github.com/znat/parrotflow/issues/17)) ([411dfda](https://github.com/znat/parrotflow/commit/411dfda2f8044f298717cdafd55e32854644b67f))
* notice when a newer version exists, after it has aged ([#14](https://github.com/znat/parrotflow/issues/14)) ([8056802](https://github.com/znat/parrotflow/commit/8056802a10ad6d725465986248bc2dd3127f4f47))
* several activation phrases, and one said inside a dictation ([#16](https://github.com/znat/parrotflow/issues/16)) ([1e105cd](https://github.com/znat/parrotflow/commit/1e105cd7f4e278a2b8d884c9fbc48d0c0a4ff8f8))


### Fixes

* refuse an app that was signed by someone else ([#10](https://github.com/znat/parrotflow/issues/10)) ([896fae9](https://github.com/znat/parrotflow/commit/896fae909ed5366b9edd1973f7e0bb06698e2b7f))
* say in the app when a setting has stopped doing anything ([#11](https://github.com/znat/parrotflow/issues/11)) ([c95117c](https://github.com/znat/parrotflow/commit/c95117c003dfcd368ad8529c0c09685c15d165b4))


### Performance

* draw the menu bar icon when it changes, not ten times a second ([#12](https://github.com/znat/parrotflow/issues/12)) ([8de3492](https://github.com/znat/parrotflow/commit/8de349281da9248f03ffa6ebe6cccda83275d430))

## [0.3.0](https://github.com/znat/parrotflow/compare/v0.2.0...v0.3.0) (2026-08-02)


### Features

* configure the transcript pipeline per language, instead of flags ([#7](https://github.com/znat/parrotflow/issues/7)) ([e9e038b](https://github.com/znat/parrotflow/commit/e9e038b0bac7218ad548c1468976aeae7803d247))

## [0.2.0](https://github.com/znat/parrotflow/compare/v0.1.0...v0.2.0) (2026-08-01)


### Features

* do what was asked when no prompt matches ([f79f667](https://github.com/znat/parrotflow/commit/f79f667f365a57cb6aadd0f882175aead83db240))
* give the floating surfaces one look, and a way to look at them ([12f6ece](https://github.com/znat/parrotflow/commit/12f6ecee10e60aa8571447eb1dda1104e4449f58))
* read dates and clock times without a model, behind --dates ([b12b629](https://github.com/znat/parrotflow/commit/b12b629a7a730952953fea53e59b29319bb9ac42))
* read spoken numbers in French, and in Belgian and Swiss French ([311e34b](https://github.com/znat/parrotflow/commit/311e34b951e7c4a43355100a840d4ff637d932e7))


### Fixes

* stop release-certificate.sh dying before it prints anything ([d7f11e0](https://github.com/znat/parrotflow/commit/d7f11e0b9bc7e3452ff142de03c8a385133868b4))


### Performance

* keep the pinned model warm, and shorten the English spelling prompt ([bfd79f2](https://github.com/znat/parrotflow/commit/bfd79f23b61fb9f3ab7c6f0f27e78d51a9ac9e3e))
