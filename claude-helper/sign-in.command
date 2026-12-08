#!/bin/zsh
# ForceTouchTranslator: install Claude Code if needed, then sign in with your Claude account.
CLAUDE="$HOME/.local/bin/claude"
if [ ! -x "$CLAUDE" ]; then
  echo "Installing Claude Code (official installer from claude.ai)…"
  curl -fsSL https://claude.ai/install.sh | bash || { echo "Install failed."; read -k1; exit 1; }
fi
echo
echo "Signing in to Claude. Choose your Claude subscription account when the browser opens."
"$CLAUDE" auth login
echo
"$CLAUDE" auth status --text
echo
echo "Done. You can close this window and go back to the translator."
