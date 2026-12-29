# Every target works on the dev build by default — a separate application from
# the one people install, with its own bundle identifier, config, log, hotkey and
# menu bar icon. See scripts/variant.sh and Sources/ParrotFlow/AppVariant.swift.
#
# Add VARIANT=release to act on the shipped app instead:
#
#   make run                      # build and launch ParrotFlow Dev
#   make logs                     # tail the dev log
#   VARIANT=release make logs      # tail the installed app's log
#
# `make release` always builds the release variant regardless.
export VARIANT ?= dev

V := . scripts/variant.sh &&

.PHONY: app run install uninstall uninstall-dev uninstall-release stop clean \
        reset-permissions fresh-setup logs dev-certificate release release-certificate \
        try-install which hooks test

## Build the app bundle into .build/
app:
	@scripts/build-app.sh

## Build and launch it (replaces the running instance of this variant only)
run: stop app
	@$(V) open ".build/$$APP_NAME.app" && echo "==> $$DISPLAY_NAME is in your menu bar."

## Copy into /Applications and relaunch — permissions are far more stable
## there than in .build.
##
## Stopping first is not tidiness. Replacing the bundle under a running process
## leaves it executing an image that no longer exists: it keeps its menu bar
## icon and answers nothing, which reads as the app being broken rather than as
## the install having half happened. Relaunching after is the other half — an
## install you have to remember to follow with a launch is one you will forget.
install: stop app
	@$(V) rm -rf "/Applications/$$APP_NAME.app" \
	  && cp -R ".build/$$APP_NAME.app" /Applications/ \
	  && open "/Applications/$$APP_NAME.app" \
	  && echo "==> Installed and launched /Applications/$$APP_NAME.app"

## Quit, remove, and forget its permission grants — the things a test cycle
## needs undone together, so a stale grant or a leftover copy never survives
## into the next install. config.yaml and vocabulary.yaml are left alone: that
## is tuning, not install state.
##
## Uses VARIANT like everything else here, which defaults to dev — the one
## you are working on, running the whole time you are testing the other one.
## `make uninstall` typed without thinking wipes that one. uninstall-dev and
## uninstall-release below name the variant instead of trusting the default.
uninstall: stop reset-permissions
	@$(V) rm -rf "/Applications/$$APP_NAME.app" \
	  && echo "==> $$DISPLAY_NAME fully uninstalled — config left in ~/$$CONFIG_DIR"

## The unambiguous forms — ignore whatever VARIANT is set to.
uninstall-dev:
	@$(MAKE) --no-print-directory uninstall VARIANT=dev

uninstall-release:
	@$(MAKE) --no-print-directory uninstall VARIANT=release

## Quit this variant. The other one keeps running.
stop:
	@$(V) pkill -f "$$APP_NAME.app/Contents/MacOS/$$EXECUTABLE_NAME" 2>/dev/null || true

## Print which app this variant refers to, and where its things live
which:
	@$(V) printf '  variant     %s\n  app         %s.app\n  bundle id   %s\n  config      ~/%s/config.yaml\n  log         ~/Library/Logs/%s\n' \
	  "$$VARIANT" "$$APP_NAME" "$$BUNDLE_ID" "$$CONFIG_DIR" "$$LOG_NAME"

## Create a self-signed cert so permissions survive rebuilds (asks for your password)
dev-certificate:
	@scripts/dev-certificate.sh

## Build the release artefacts into dist/ (what a user downloads)
release:
	@scripts/release.sh

## Create the certificate release builds are signed with — run once, ever
release-certificate:
	@scripts/release-certificate.sh

## Every check that runs without a model, a microphone or a screen — the same
## scripts CI runs, in the same order. Keep this list and
## .github/workflows/checks.yml in step.
##
## Not here, and not skippable if you touched a prompt: check-grammar,
## check-routing and check-spelling need Ollama and gemma4:e4b,
## check-context-spelling needs the sentence model cached, and check-inplace
## needs a real screen, the Accessibility grant and tmux. Run those by hand and
## put the numbers in the pull request.
CHECKS := replacements pipeline pipeline-config wake split dates keyed \
          transform-folders eval audio-recovery possessive word-gate suggest input join \
          profiles span-rule clipboard landing default-config vocabulary-config learn \
          signing-identity no-voice sound slot-tokenizer sentence-case term-uses \
          edit-diff sentence-open invented-tail sentence-window lowercase-refused \
          selector sound-group trace-edits app-offsets terminal-grid catalogue claude-voice mini-plugin \
          term-judge judge-memory ordinary-leave judge-adapter retired-models tagger

## A shipped transform keeps its case set in its own folder and scores it with
## a script beside it, not with scripts/check-<name>.sh.
SCORERS := built-in/transforms/dates/score.py built-in/transforms/numbers/score.py \
           built-in/transforms/money/score.py built-in/transforms/model_names/score.py

test:
	@swift build -c release
	@if command -v swiftlint >/dev/null; then \
	  swiftlint lint --quiet; \
	else \
	  echo "==> swiftlint is not installed, lint skipped"; \
	fi
	@if command -v ruff >/dev/null; then \
	  git ls-files -z '*.py' | xargs -0 ruff check --quiet; \
	else \
	  echo "==> ruff is not installed, lint skipped"; \
	fi
	@if command -v shellcheck >/dev/null; then \
	  git ls-files -z '*.sh' scripts/githooks/commit-msg | xargs -0 shellcheck; \
	else \
	  echo "==> shellcheck is not installed, lint skipped"; \
	fi
	@failed=""; \
	for c in $(CHECKS); do \
	  printf '\n==> %s\n' "$$c"; \
	  scripts/check-$$c.sh || failed="$$failed $$c"; \
	done; \
	for s in $(SCORERS); do \
	  printf '\n==> %s\n' "$$s"; \
	  $$s || failed="$$failed $$s"; \
	done; \
	if [ -n "$$failed" ]; then printf '\nFailed:%s\n' "$$failed"; exit 1; fi; \
	printf '\nEvery check passed.\n'

## Point git at scripts/githooks, so commit subjects are checked before they
## land. Once per clone: hooks are not cloned with the repository.
hooks:
	@git config core.hooksPath scripts/githooks
	@echo "==> Commit subjects are now checked against Conventional Commits."

.PHONY: repo-settings

## Compare GitHub's own settings for the repository with .github/repo.yml.
## Reads only. Writing them is `scripts/repo-settings.sh --apply`, kept out of
## here on purpose: a target that changes the live repository is one you can
## run by mistake.
repo-settings:
	@scripts/repo-settings.sh

## Rehearse the curl install against dist/. Leaves /Applications alone, but does
## quit a running release build — the installer will not leave two of them
## fighting over the hotkey.
##
## The export reaches scripts/release.sh through the prerequisite. Without it
## release.sh refuses to build without a Developer ID, which is what stops a
## mis-signed release reaching users — see the note there.
## TRY_DEST=/Applications rehearses where TCC will actually keep a grant.
## /tmp is world-writable and an app there may never appear in the
## Accessibility list, so the permission half cannot be tested from there.
##
## The directory is no longer cleared first. install.sh replaces the bundle
## itself, and an `rm -rf` of a path somebody can pass in is one keystroke
## from deleting /Applications.
TRY_DEST ?= /tmp/parrotflow-try
try-install: export PARROTFLOW_REHEARSAL = 1
try-install: release
	@mkdir -p "$(TRY_DEST)"
	@PARROTFLOW_BASE_URL="file://$(PWD)/dist" \
	 PARROTFLOW_DEST="$(TRY_DEST)" sh scripts/install.sh

## Put this variant back to a first run and install it again — the setup
## screen with something to do. Forgets its permissions, deletes its models,
## removes eSpeak NG, then builds and launches. It does not ask — it prints
## each thing as it does it. Options are in `scripts/fresh-setup.sh --help`;
## pass them through with ARGS, as in `make fresh-setup ARGS=--config`.
fresh-setup:
	@scripts/fresh-setup.sh $(ARGS)

## Forget this variant's permission grants so macOS prompts again
reset-permissions:
	@$(V) tccutil reset Microphone "$$BUNDLE_ID" || true
	@$(V) tccutil reset Accessibility "$$BUNDLE_ID" || true
	@$(V) tccutil reset ListenEvent "$$BUNDLE_ID" || true
	@$(V) echo "==> Permissions reset for $$BUNDLE_ID"

## Tail this variant's log
logs:
	@$(V) touch "$(HOME)/Library/Logs/$$LOG_NAME" \
	  && tail -f "$(HOME)/Library/Logs/$$LOG_NAME"

clean: stop
	@rm -rf .build dist
