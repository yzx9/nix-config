# Discover .nix files recursively, except this entry point and files or directories
# starting with `_` or `.`. Files are outer features unless a directory suffix
# like foo_home/ sets a native scope (home, system, nixos, darwin). The nearest
# suffix wins; explicit filenames like home.nix or foo_home.nix take precedence.
lib: (import ../lib/feature-files.nix lib).discover ./.
