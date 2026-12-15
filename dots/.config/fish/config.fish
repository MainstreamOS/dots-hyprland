# Commands to run in interactive sessions can go here
if status is-interactive
    # No greeting
    set fish_greeting

    # Use starship. Its init script is cached per binary: pacman gives a binary its
    # build time, so an upgrade is caught by a changed mtime, not a newer one.
    function starship_transient_prompt_func
        starship module character
    end
    if test "$TERM" != "linux"
        set -l _starship_bin (command -s starship)
        if test -n "$_starship_bin"
            set -l _starship_dir "$HOME/.cache/starship"
            set -l _starship_cache "$_starship_dir/init-"(path mtime -- "$_starship_bin")".fish"
            if not test -s "$_starship_cache"
                mkdir -p "$_starship_dir"
                set -l _starship_old $_starship_dir/init-*.fish
                test -n "$_starship_old"; and rm -f $_starship_old
                "$_starship_bin" init fish --print-full-init > "$_starship_cache.$fish_pid"
                and mv -f "$_starship_cache.$fish_pid" "$_starship_cache"
            end
            source "$_starship_cache"
            enable_transience
        end
    end

    # Colors
    if test "$TERM" != "linux"; and test -f ~/.local/state/quickshell/user/generated/terminal/sequences.txt
        cat ~/.local/state/quickshell/user/generated/terminal/sequences.txt
    end

    # Aliases
    # kitty doesn't clear properly so we need to do this weird printing
    alias clear "printf '\033[2J\033[3J\033[1;1H'"
    alias celar "printf '\033[2J\033[3J\033[1;1H'"
    alias claer "printf '\033[2J\033[3J\033[1;1H'"
    alias pamcan pacman
    alias q 'qs -c ii'
    if test -x "$HOME/.config/mainstream/mainstream-fetch.sh"
        alias fastfetch "$HOME/.config/mainstream/mainstream-fetch.sh"
    end
    if test "$TERM" != "linux"
        alias ls 'eza --icons=auto'
    end
    if test "$TERM" = "xterm-kitty"
        alias ssh 'kitten ssh'
    end
end
