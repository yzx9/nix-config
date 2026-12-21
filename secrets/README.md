# Native age identities

**Do not activate the native-only configuration against the old SSH ciphertexts.**

The empty `.pub` files are slots for public recipients, not usable keys. Keep the private
identities outside the checkout and the Nix store; provision them before first boot or
activation, and back them up separately from SSH. Use `nix develop` for `age`, `jq` and `just`.

Generate each identity **once**, on its own machine, only for the corresponding slots.

```sh
# System (run in a shell with age-keygen on PATH)
sudo install -d -m 700 /etc/agenix
sudo "$(command -v age-keygen)" -pq -o /etc/agenix/identity.txt
sudo "$(command -v age-keygen)" -y /etc/agenix/identity.txt

# User
mkdir -p "$HOME/.config/agenix"
chmod 700 "$HOME/.config/agenix"
age-keygen -pq -o "$HOME/.config/agenix/identity.txt"
age-keygen -y "$HOME/.config/agenix/identity.txt"
```

Copy just the single `age1pq1…` line from each `-y` command into its `.pub` file. Keep
the private files mode `0600`.
