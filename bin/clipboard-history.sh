#!/bin/sh
# ~/.local/bin/clipboard-history.sh — Menu historique presse-papier texte + images (Win + Maj + V)

# S'assurer que le daemon greenclip tourne
if ! pgrep -x greenclip >/dev/null 2>&1; then
    greenclip daemon >/dev/null 2>&1 &
    sleep 0.2
fi

# Sauvegarder la fenêtre active
ACTIVE_WIN=$(xdotool getactivewindow 2>/dev/null || true)

# Menu dmenu Catppuccin Mocha compact (10 lignes max)
CHOICE=$(greenclip print | grep . | dmenu -c -i -l 10 -p "📋 Presse-papier:" \
    -nb "#1e1e2e" -nf "#cdd6f4" -sb "#45475a" -sf "#89b4fa")

if [ -n "$CHOICE" ]; then
    # Remet le texte OU l'image sélectionnée dans le presse-papiers
    greenclip print "$CHOICE" >/dev/null 2>&1

    # Refocaliser et coller (laisser le temps a greenclip de charger l'image dans CLIPBOARD)
    if [ -n "$ACTIVE_WIN" ]; then
        xdotool windowactivate "$ACTIVE_WIN" 2>/dev/null || true
        sleep 0.15
        WIN_CLASS=$(xprop -id "$ACTIVE_WIN" WM_CLASS 2>/dev/null || true)
        if echo "$WIN_CLASS" | grep -qiE "kitty|alacritty|terminal|xterm"; then
            xdotool key --clearmodifiers ctrl+shift+v 2>/dev/null || true
        else
            xdotool key --clearmodifiers ctrl+v 2>/dev/null || true
        fi
    fi
fi
