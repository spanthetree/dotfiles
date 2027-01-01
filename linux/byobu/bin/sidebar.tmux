# The outer tmux of bin/sidebar.py: one small server per terminal, holding the sidebar and an ordinary byobu client (%0).
# It keeps no keys but the ones below, so everything else reaches byobu.
set -g prefix None
set -g prefix2 None
unbind -a -T root
unbind -a -T prefix
set -g status off
set -g mouse on
set -g focus-events on
set -g escape-time 10
set -g set-clipboard on
set -g allow-passthrough on
set -g extended-keys on
set -g default-terminal tmux-256color
set -as terminal-features ',*:RGB:extkeys:clipboard'
set -g base-index 0
set -g pane-base-index 0
# ends with its terminal
set -g destroy-unattached on
# The separator: the line's glyph in its own background colour, so a solid bar
set -g pane-border-style 'fg=#34294f,bg=#34294f'
set -g pane-active-border-style 'fg=#34294f,bg=#34294f'
# not client-resized: that runs before the panes get their new sizes
set-hook -g window-resized "if -F '#{!=:#{window_panes},1}' 'resize-pane -t :.0 -x 34'"

# Alt-S: show and enter the sidebar, or hide it. Hidden, it waits in a window of its own, so it comes back at once as it was
bind -n M-s {
  if -F '#{==:#{window_panes},1}' {
    if -F '#{==:#{session_windows},1}' {
      split-window -hbf -l 34 -t %0 '$HOME/.config/byobu/bin/sidebar.py ui'
    } {
      join-pane -hbf -l 34 -s :sidebar -t %0
    }
  } {
    break-pane -d -n sidebar -s :.0
  }
}
# Alt-Right: from the sidebar back to byobu. byobu's Alt-Left at its left edge comes the other way (profile.tmux)
bind -n M-Right if -F '#{==:#{pane_id},%0}' { send-keys M-Right } { select-pane -t %0 }
# Ctrl-Shift-T and -N: tmux drops the Shift on its way to a program that hasn't asked for extended keys, and byobu's tmux
# hasn't. So pass on what kitty and Windows Terminal send for them
bind -n C-S-t select-pane -t %0 \; send-keys -t %0 -l "\e[116;6u"
bind -n C-S-n select-pane -t %0 \; send-keys -t %0 -l "\e[110;6u"
bind -n MouseDown1Pane select-pane -t = \; send-keys -M
