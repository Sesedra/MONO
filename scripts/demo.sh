#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# A guided demonstration of MONO 0.3.0 for one person at the Mac, and an
# unattended check of the same copy for whoever integrates.
#
#   scripts/demo.sh                guided: Island, Clipboard, Command, calculator,
#                                  Windows (permission, placement, undo), a work profile
#   scripts/demo.sh --check        unattended: build, launch, drive what needs nobody
#                                  and no permission, verify, clean up; exit 1 on failure
#   scripts/demo.sh --skip-build   reuse build/Demo/MONO.app (either mode)
#
# Everything runs on a separate *demo copy*: a Debug build with the bundle
# identifier studio.sedra.mono.demo, its own preferences domain and a temporary
# data folder. Your installed MONO, its preferences and its clipboard history
# are never read, written, signalled or quit. Everything the demo copy stored
# is deleted at the end (see cleanup below), also when you stop with ⌃C.
#
# What this script does NOT do, on purpose:
#   - it never writes to the pasteboard: it prints sample lines and asks you
#     to copy them yourself;
#   - it never asks macOS for a permission, never grants or resets one
#     (no tccutil): Accessibility for the demo copy is your decision, the
#     placement steps are skipped if you say no;
#   - it posts no key and no pointer event: you press the shortcuts;
#   - in --check mode it never asks Windows to place anything, so no window
#     moves even if the demo copy was allowed in an earlier session.
#
# The Debug build is used because it can raise synthetic activities on demand
# (mono://debug/…). They are labelled as synthetic below; everything else you
# see is real.
#
# Messages are in French when your shell locale is French, English otherwise.
#
# Written by the QA agent of iteration 03, who may not launch MONO. The lead
# ran `--check` on this Mac (2026-12-23): fourteen checks pass, after one
# correction (an emptied preferences domain still answers `defaults read`).
# The guided mode, which needs a person, has not been run end to end.

source "$(dirname "$0")/lib.sh"

DEMO_ID="studio.sedra.mono.demo"
OWNER_ID="studio.sedra.mono"
DEMO_DIR="$BUILD_DIR/Demo"
DEMO_APP="$DEMO_DIR/$APP_NAME.app"
DEMO_BIN="$DEMO_APP/Contents/MacOS/$APP_NAME"
MODE="guided"
SKIP_BUILD=0
DEMO_PID=""
WORK=""
FAILURES=0
GRANTED=0

for argument in "$@"; do
  case "$argument" in
    --check) MODE="check" ;;
    --skip-build) SKIP_BUILD=1 ;;
    -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown argument '$argument' (use: --check, --skip-build)" ;;
  esac
done

# The identifier this script works on is fixed and is not the owner's. The
# checks below exist so that a later edit cannot point the cleanup elsewhere.
[[ "$DEMO_ID" == "studio.sedra.mono.demo" && "$DEMO_ID" != "$OWNER_ID" ]] || die "refusing to run: unexpected demo identifier '$DEMO_ID'"
[[ "$DEMO_APP" == "$BUILD_DIR/Demo/"* ]] || die "refusing to run: the demo copy must live under $BUILD_DIR/Demo"

case "${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}" in fr*) FR=1 ;; *) FR=0 ;; esac
# say "<english>" "<français>"
say()  { if (( FR )); then printf '%s\n' "$2"; else printf '%s\n' "$1"; fi; }
step() { printf '\n\033[1m%s\033[0m\n' "$(if (( FR )); then printf '%s' "$2"; else printf '%s' "$1"; fi)"; }
pause() {
  local answer=""
  if (( FR )); then read -r -p "   ↩ Entrée pour continuer… " answer || true; else read -r -p "   ↩ Return to continue… " answer || true; fi
}
# confirm "<english question>" "<question en français>": true for yes. No is the default.
confirm() {
  local answer=""
  if (( FR )); then read -r -p "   $2 [o/N] " answer || true; else read -r -p "   $1 [y/N] " answer || true; fi
  case "$answer" in y|Y|yes|o|O|oui) return 0 ;; *) return 1 ;; esac
}

# ------------------------------------------------------------------ process

# True when $1 is a live process whose executable is the demo binary.
is_ours() {
  local pid="$1" command
  [[ -n "$pid" ]] || return 1
  command="$(ps -o command= -p "$pid" 2>/dev/null || true)"
  [[ "$command" == "$DEMO_BIN"* ]]
}

# Sends one mono:// command to the demo copy, addressed by its path: a bare
# `open mono://…` would go to whichever copy LaunchServices prefers.
url() { open -a "$DEMO_APP" "mono://$1"; }

stop_demo() {
  [[ -n "$DEMO_PID" ]] || return 0
  if is_ours "$DEMO_PID"; then
    kill -TERM "$DEMO_PID" 2>/dev/null || true
    # Wait for it to exit: it writes its preferences one last time on the way
    # out, and deleting them before that would leave them behind.
    local i
    for i in $(seq 1 60); do is_ours "$DEMO_PID" || break; sleep 0.1; done
    if is_ours "$DEMO_PID"; then
      warn "the demo copy (pid $DEMO_PID) did not exit on TERM; sending KILL"
      kill -KILL "$DEMO_PID" 2>/dev/null || true
      sleep 0.5
    fi
  fi
  DEMO_PID=""
}

# Removes one folder the demo copy may have created, only if its path ends
# with the demo identifier.
remove_demo_folder() {
  local folder="$1"
  case "$folder" in
    "$HOME/Library/"*"$DEMO_ID"|"$HOME/Library/"*"$DEMO_ID.savedState") rm -rf "$folder" ;;
    *) warn "not removing unexpected path: $folder" ;;
  esac
}

# True when the demo copy's preferences domain holds nothing. `defaults read`
# succeeds, with "{ }", on a domain whose file is an empty dictionary, which
# is what cfprefsd leaves behind after `defaults delete` (seen on the real
# app, iteration 03): the test is on the content, not on the exit status.
demo_prefs_empty() {
  [[ -z "$(defaults read "$DEMO_ID" 2>/dev/null | tr -d '{}[:space:]')" ]]
}

# Deletes the demo copy's own preferences domain, never the owner's, and the
# empty file that may be left where the domain was.
delete_demo_prefs() {
  defaults delete "$DEMO_ID" >/dev/null 2>&1 || true
  local file="$HOME/Library/Preferences/$DEMO_ID.plist"
  if [[ -f "$file" ]] && demo_prefs_empty; then rm -f "$file"; fi
}

cleanup() {
  local status=$?
  trap - EXIT INT TERM
  stop_demo
  [[ -n "$WORK" && -d "$WORK" ]] && rm -rf "$WORK"
  delete_demo_prefs
  remove_demo_folder "$HOME/Library/Application Support/$DEMO_ID"
  remove_demo_folder "$HOME/Library/Caches/$DEMO_ID"
  remove_demo_folder "$HOME/Library/Saved Application State/$DEMO_ID.savedState"
  say "Demo copy stopped; its preferences, its temporary data folder and what it recorded were deleted." \
      "Copie de démonstration arrêtée ; ses préférences, son dossier de données temporaire et ce qu'elle a enregistré ont été supprimés."
  if (( GRANTED )); then
    say "You allowed the demo copy in Accessibility. To remove it: System Settings ▸ Privacy & Security ▸ Accessibility, select the MONO entry (the copy in build/Demo), press “−”. macOS keeps the entry until you do." \
        "Vous avez autorisé la copie de démonstration dans Accessibilité. Pour la retirer : Réglages Système ▸ Confidentialité et sécurité ▸ Accessibilité, sélectionnez l'entrée MONO (la copie de build/Demo), appuyez sur « − ». macOS conserve l'entrée tant que vous ne le faites pas."
  fi
  if [[ "$MODE" == "check" && "$status" == "0" && "$FAILURES" != "0" ]]; then status=1; fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# ------------------------------------------------------------- build, launch

prepare() {
  step "Preparing the demo copy" "Préparation de la copie de démonstration"
  if [[ -n "$(pgrep -f "^$DEMO_BIN" 2>/dev/null || true)" ]]; then
    die "a demo copy is already running ($DEMO_BIN); quit it first: this script only stops the copy it started"
  fi
  if (( ! SKIP_BUILD )); then
    MONO_BUNDLE_ID="$DEMO_ID" "$ROOT/scripts/build.sh" debug >/dev/null
    rm -rf "$DEMO_DIR"
    mkdir -p "$DEMO_DIR"
    # Moved, not copied: one bundle with the demo identifier, at one path.
    mv "$BUILD_DIR/Debug/$APP_NAME.app" "$DEMO_APP"
  fi
  [[ -x "$DEMO_BIN" ]] || die "no demo copy at $DEMO_APP (run without --skip-build)"
  local identifier
  identifier="$(plutil -extract CFBundleIdentifier raw -o - "$DEMO_APP/Contents/Info.plist" 2>/dev/null || true)"
  [[ "$identifier" == "$DEMO_ID" ]] || die "the copy at $DEMO_APP has the identifier '$identifier', not $DEMO_ID: refusing to launch it"

  WORK="$(mktemp -d "${TMPDIR:-/tmp}/mono-demo.XXXXXX")"
  mkdir -p "$WORK/clipboard"

  # The demo copy starts from its own defaults: a domain left by an
  # interrupted run is removed first. Then: no welcome window.
  defaults delete "$DEMO_ID" >/dev/null 2>&1 || true
  defaults write "$DEMO_ID" mono.app.hasCompletedOnboarding -bool true
}

launch() {
  # -mono.automation.trusted lets this script turn Clipboard and Windows on
  # by URL in the demo copy. Without it MONO refuses (any web page can open
  # a mono:// URL). -mono.clipboard.storageDirectory keeps what Clipboard
  # records in the temporary folder.
  open -n "$DEMO_APP" --args -mono.clipboard.storageDirectory "$WORK/clipboard" -mono.automation.trusted YES
  local i
  for i in $(seq 1 100); do
    DEMO_PID="$(pgrep -f "^$DEMO_BIN" 2>/dev/null | head -1 || true)"
    [[ -n "$DEMO_PID" ]] && break
    sleep 0.2
  done
  is_ours "$DEMO_PID" || die "the demo copy did not start"
  # Its modules start asynchronously.
  sleep 2
}

# ------------------------------------------------------------------- --check

pass() { printf '  \033[32mPASS\033[0m  %s\n' "$1"; }
fail() { printf '  \033[31mFAIL\033[0m  %s\n' "$1"; FAILURES=$((FAILURES + 1)); }

# expect_log "<text>" "<what it proves>": the demo copy wrote a line holding
# <text> to the system log since it started. The subsystem is the same for
# every copy of MONO; the process identifier tells this one apart.
expect_log() {
  local needle="$1" label="$2" i line
  for i in $(seq 1 12); do
    # Same predicate as scripts/perf.sh.
    line="$(/usr/bin/log show --last 5m --style compact --info \
              --predicate "subsystem == \"$OWNER_ID\" AND processID == $DEMO_PID AND eventMessage CONTAINS \"$needle\"" \
              2>/dev/null | grep -F -- "$needle" | tail -1 || true)"
    if [[ -n "$line" ]]; then pass "$label"; return 0; fi
    sleep 1
  done
  fail "$label (no log line containing: $needle)"
  return 0
}

expect_alive() {
  if is_ours "$DEMO_PID"; then pass "$1"; else fail "$1 (the demo copy is not running)"; fi
}

run_check() {
  prepare
  launch
  step "Checking the demo copy (nobody needs to touch anything; do not type for a few seconds)" \
       "Vérification de la copie de démonstration (ne touchez à rien ; ne tapez rien pendant quelques secondes)"
  expect_alive "the demo copy is running"
  expect_log "launch state:" "it logged its state after launch"

  url "action/island.open"
  expect_log "mono:// action/island.open: success" "the Island opens by URL"
  url "action/island.close"
  expect_log "mono:// action/island.close: success" "the Island closes by URL"
  url "diagnostics/latency"
  expect_log "island opening latency:" "the opening latency is logged"

  # Opens the palette, sets twelve fixed queries, closes it. Nothing is activated.
  url "diagnostics/command"
  expect_log "command diagnostics: applications" "Command lists applications and answers twelve fixed queries"

  # Windows is switched on and off. Nothing is placed: no placement is asked.
  url "module/windows/on"
  expect_log "mono:// module/windows/on: running" "Windows starts without the Accessibility permission"
  url "module/windows/off"
  expect_log "mono:// module/windows/off: disabled" "Windows stops"

  # Clipboard records what is copied on this Mac while it is on: it is
  # switched off again at once, and its folder is deleted at the end.
  url "module/clipboard/on"
  expect_log "mono:// module/clipboard/on: running" "Clipboard starts on a temporary folder"
  url "module/clipboard/off"
  expect_log "mono:// module/clipboard/off: disabled" "Clipboard stops"

  url "no/such/command"
  expect_log "ignored an unknown mono:// command" "an unknown command is ignored"

  expect_alive "the demo copy survived every command"

  stop_demo
  if [[ -z "$(pgrep -f "^$DEMO_BIN" 2>/dev/null || true)" ]]; then pass "the demo copy exited"; else fail "the demo copy exited"; fi
  delete_demo_prefs
  if demo_prefs_empty; then pass "its preferences domain holds nothing"; else fail "its preferences domain holds nothing"; fi

  if (( FAILURES )); then
    printf '\n%s check(s) failed.\n' "$FAILURES"
  else
    printf '\nAll checks passed. Not covered: anything a person must see, press or allow (docs/testing.md).\n'
  fi
}

# -------------------------------------------------------------------- guided

run_guided() {
  prepare
  if pgrep -f "/Applications/$APP_NAME.app/Contents/MacOS/$APP_NAME" >/dev/null 2>&1; then
    say "Your installed MONO is running. Two copies means two Islands in the same place and shortcuts held by the first one. For a clean demonstration, quit yours from its menu bar icon now. This script does not quit it for you." \
        "Votre MONO installé est en cours d'exécution. Deux copies, ce sont deux Island au même endroit et des raccourcis tenus par la première. Pour une démonstration propre, quittez le vôtre maintenant depuis son icône de barre de menus. Ce script ne le quitte pas à votre place."
    pause
  fi
  launch

  step "1. The Island at rest and under the pointer" "1. L'Island au repos et sous le pointeur"
  say "Top centre of the screen: the Island shows battery and time, and nothing moves.
   Move the pointer onto it and stay: it opens. Cross it quickly: it must not open. Move away: it closes.
   Click just beside it: the click must reach what is underneath." \
      "En haut au centre de l'écran : l'Island affiche la batterie et l'heure, et rien ne bouge.
   Amenez le pointeur dessus et restez : elle s'ouvre. Traversez-la vite : elle ne doit pas s'ouvrir. Éloignez-vous : elle se referme.
   Cliquez juste à côté : le clic doit atteindre ce qui est dessous."
  pause

  step "2. Escape belongs to the application in front" "2. Échap appartient à l'application au premier plan"
  url "action/island.open"
  say "The Island was opened by a command, not from the keyboard. Press Escape here in the terminal:
   the Island must STAY open (Escape went to the terminal, not to MONO)." \
      "L'Island a été ouverte par une commande, pas au clavier. Appuyez sur Échap ici, dans le terminal :
   l'Island doit RESTER ouverte (Échap est allé au terminal, pas à MONO)."
  pause
  url "action/island.close"
  say "Now press ⌃⌥I: the Island opens from the keyboard. Press Escape: this time it closes. Press Escape again: the terminal receives it." \
      "Appuyez maintenant sur ⌃⌥I : l'Island s'ouvre au clavier. Appuyez sur Échap : cette fois elle se ferme. Encore Échap : le terminal le reçoit."
  pause

  step "3. Activities and priority (synthetic data)" "3. Activités et priorité (données de synthèse)"
  say "Three activities are sent at the same instant: a reminder (high priority), a copy (low), a track change (normal).
   The reminder shows first, then the track although it arrived after the copy, then the copy." \
      "Trois activités sont envoyées au même instant : un rappel (priorité haute), une copie (basse), un changement de piste (normale).
   Le rappel s'affiche d'abord, puis la piste bien qu'arrivée après la copie, puis la copie."
  pause
  url "debug/burst"
  sleep 11
  url "debug/silent/on"
  say "Silent mode is on. A copy is announced now: nothing must appear. Then a critical battery alert: it must." \
      "Le mode silencieux est activé. Une copie est annoncée maintenant : rien ne doit apparaître. Puis une alerte batterie critique : elle doit apparaître."
  url "debug/activity/clipboard"
  sleep 3
  url "debug/activity/critical"
  sleep 4
  url "debug/silent/off"
  pause

  step "4. Clipboard" "4. Clipboard"
  say "Clipboard is about to be turned on IN THE DEMO COPY ONLY. From then until this step ends it records everything
   copied on this Mac, into a temporary folder that is deleted at the end. Do not copy anything private meanwhile." \
      "Clipboard va être activé DANS LA COPIE DE DÉMONSTRATION UNIQUEMENT. Jusqu'à la fin de cette étape, elle enregistre tout ce qui
   est copié sur ce Mac, dans un dossier temporaire supprimé à la fin. Ne copiez rien de privé pendant ce temps."
  pause
  url "module/clipboard/on"
  sleep 2
  say "Select each of the three lines below and copy it (⌘C). This script does not copy them for you:" \
      "Sélectionnez chacune des trois lignes ci-dessous et copiez-la (⌘C). Ce script ne les copie pas à votre place :"
  printf '\n      MONO demonstration, first line\n      https://example.com/mono-demo\n      #FF8A3D\n\n'
  say "Each copy is acknowledged on the Island without showing its content.
   Press ⌃⌥V: the history opens over the terminal. Type “demo”: the list narrows. ↑ ↓ move; Return copies the item back
   and closes; paste it here with ⌘V. Open it again and press Escape: it closes and the terminal has the keyboard." \
      "Chaque copie est signalée sur l'Island sans montrer son contenu.
   Appuyez sur ⌃⌥V : l'historique s'ouvre par-dessus le terminal. Tapez « demo » : la liste se réduit. ↑ ↓ déplacent ; Entrée recopie
   l'élément et ferme ; collez-le ici avec ⌘V. Rouvrez-le et appuyez sur Échap : il se ferme et le terminal a le clavier."
  pause
  url "module/clipboard/off"
  say "Clipboard is off again in the demo copy: nothing more is recorded." \
      "Clipboard est de nouveau désactivé dans la copie de démonstration : plus rien n'est enregistré."

  step "5. Command" "5. Command"
  say "With the terminal in front, press ⌃⇧Space: the palette opens and the terminal's window stays active-looking.
   Type “term”: applications are listed. ↑ ↓ move the selection (it wraps). ⌘K or Tab shows the actions of the row; Escape goes back.
   Type “island”: MONO's own commands. Nothing runs while you type: only Return or a click does.
   Press Escape: the palette closes. Type a letter: it must arrive in the terminal." \
      "Le terminal au premier plan, appuyez sur ⌃⇧Espace : la palette s'ouvre et la fenêtre du terminal garde son aspect actif.
   Tapez « term » : des applications sont listées. ↑ ↓ déplacent la sélection (elle boucle). ⌘K ou Tab montre les actions de la ligne ; Échap revient.
   Tapez « island » : les commandes de MONO. Rien ne s'exécute pendant la frappe : seuls Entrée ou un clic le font.
   Appuyez sur Échap : la palette se ferme. Tapez une lettre : elle doit arriver dans le terminal."
  pause

  step "6. Calculator" "6. Calculatrice"
  say "⌃⇧Space again. Type 12*4 : the first row reads 48. Type 200+10% : 220. Type 1,5+2,5 : 4. Type 2+ : a calm sentence, no result.
   On a result press Return: the palette closes and the result is on the pasteboard (you copied it). Paste it here with ⌘V." \
      "De nouveau ⌃⇧Espace. Tapez 12*4 : la première ligne indique 48. Tapez 200+10% : 220. Tapez 1,5+2,5 : 4. Tapez 2+ : une phrase calme, pas de résultat.
   Sur un résultat, appuyez sur Entrée : la palette se ferme et le résultat est dans le presse-papiers (vous l'avez copié). Collez-le ici avec ⌘V."
  pause

  step "7. Windows: the permission, explained first" "7. Windows : la permission, expliquée d'abord"
  url "module/windows/on"
  sleep 1
  say "Windows is now on in the demo copy. Nothing was asked of macOS.
   Click this terminal window, then press ⌃⌥←. MONO shows its own explanation (“Moving windows needs your permission”),
   state “Not granted”. The terminal window has not moved and macOS has shown no alert. Press Escape to close the explanation." \
      "Windows est maintenant activé dans la copie de démonstration. Rien n'a été demandé à macOS.
   Cliquez sur cette fenêtre de terminal, puis appuyez sur ⌃⌥←. MONO affiche sa propre explication (« Déplacer les fenêtres demande votre autorisation »),
   état « Non accordée ». La fenêtre du terminal n'a pas bougé et macOS n'a affiché aucune alerte. Appuyez sur Échap pour fermer l'explication."
  pause
  say "The next steps move a window, which needs the Accessibility permission FOR THE DEMO COPY (a separate application for macOS:
   your installed MONO is not concerned). This is optional and entirely your decision; this script cannot and does not grant it." \
      "Les étapes suivantes déplacent une fenêtre, ce qui demande la permission Accessibilité POUR LA COPIE DE DÉMONSTRATION (une application distincte
   pour macOS : votre MONO installé n'est pas concerné). C'est facultatif et c'est votre décision ; ce script ne peut pas l'accorder et ne le fait pas."
  if confirm "Do the placement steps (you will allow the demo copy yourself in System Settings)?" \
             "Faire les étapes de placement (vous autoriserez vous-même la copie de démonstration dans Réglages Système) ?"; then
    GRANTED=1
    say "Press ⌃⌥← again, then Continue in MONO's panel: macOS shows its alert. Open System Settings from it and switch on the MONO entry
   in Privacy & Security ▸ Accessibility. Come back: MONO's panel says “Granted” when you click it." \
        "Appuyez de nouveau sur ⌃⌥←, puis sur Continuer dans le panneau de MONO : macOS affiche son alerte. Ouvrez Réglages Système depuis celle-ci et activez
   l'entrée MONO dans Confidentialité et sécurité ▸ Accessibilité. Revenez : le panneau de MONO indique « Accordée » quand vous cliquez dessus."
    pause

    step "8. Windows: placement, picker, restore" "8. Windows : placement, sélecteur, restauration"
    say "Choose the window to move: this terminal window is a good one. Click it, then:
   ⌃⌥←  left half      ⌃⌥→  right half      ⌃⌥↩  maximise (the menu bar and the Dock stay visible)
   Each fills exactly its area between the menu bar and the Dock. A terminal sizes by character cell: MONO may say it was limited by the application.
   ⌃⌥W: the layout picker. Arrows move the selection and a translucent rectangle shows the destination; the window does not move. Escape: nothing moved.
   Finally ⌃⌥⌫ (Restore Previous Position): the window returns where it was before step 8." \
        "Choisissez la fenêtre à déplacer : cette fenêtre de terminal convient. Cliquez dessus, puis :
   ⌃⌥←  moitié gauche      ⌃⌥→  moitié droite      ⌃⌥↩  agrandir (la barre de menus et le Dock restent visibles)
   Chacune remplit exactement sa zone entre la barre de menus et le Dock. Un terminal se dimensionne par cellule de caractère : MONO peut indiquer que l'application l'a limité.
   ⌃⌥W : le sélecteur de disposition. Les flèches déplacent la sélection et un rectangle translucide montre la destination ; la fenêtre ne bouge pas. Échap : rien n'a bougé.
   Enfin ⌃⌥⌫ (Rétablir la position précédente) : la fenêtre revient où elle était avant l'étape 8."
    pause
    # A safety net, so that nothing stays moved: asks the demo copy to put the
    # window in front (this terminal: Return was just typed in it) back. If
    # it is already back, MONO answers that there is nothing to restore.
    url "action/windows.restore"

    step "9. A work profile" "9. Un profil de travail"
    url "settings/windows"
    say "MONO Control is open on Windows. Create a profile (“New Profile”), name it as you like, then “Capture Front Window”:
   the application just behind MONO Control (this terminal) is added. Give it a layout, for example Right Half.
   Press Preview…: a rectangle shows where the window would go and the list says “Will move”. Nothing has moved yet.
   Press Apply: the window goes there and the report says “Placed” (or “Placed with limits”). Close the report." \
        "MONO Control est ouvert sur Windows. Créez un profil (« Nouveau profil »), nommez-le à votre guise, puis « Capturer la fenêtre au premier plan » :
   l'application juste derrière MONO Control (ce terminal) est ajoutée. Donnez-lui une disposition, par exemple Moitié droite.
   Appuyez sur Aperçu… : un rectangle montre où irait la fenêtre et la liste indique « Sera déplacée ». Rien n'a encore bougé.
   Appuyez sur Appliquer : la fenêtre s'y place et le rapport indique « Placée » (ou « Placée avec limites »). Fermez le rapport."
    pause
    # A whole profile is one undo step.
    url "action/windows.undo"
    say "The script just asked the demo copy to undo its last placement: the window must be back where it was before the profile." \
        "Le script vient de demander à la copie de démonstration d'annuler son dernier placement : la fenêtre doit être revenue où elle était avant le profil."
    pause
  else
    say "Placement steps skipped. Nothing was asked of macOS and no window was moved." \
        "Étapes de placement ignorées. Rien n'a été demandé à macOS et aucune fenêtre n'a été déplacée."
  fi
  url "module/windows/off"

  step "10. Reduce Motion (optional)" "10. Réduire les animations (facultatif)"
  url "settings/appearance"
  say "In MONO Control ▸ Appearance set Animations to Reduced, then open the Island (⌃⌥I) and the palette (⌃⇧Space): they fade instead of moving." \
      "Dans MONO Control ▸ Apparence, réglez Animations sur Réduites, puis ouvrez l'Island (⌃⌥I) et la palette (⌃⇧Espace) : elles se fondent au lieu de bouger."
  pause

  step "Done" "Terminé"
  say "The full checklist, with a box per item, is in docs/testing.md (“Manual checklist for iteration 03”)." \
      "La checklist complète, avec une case par point, est dans docs/testing.md (« Manual checklist for iteration 03 »)."
}

if [[ "$MODE" == "check" ]]; then run_check; else run_guided; fi
