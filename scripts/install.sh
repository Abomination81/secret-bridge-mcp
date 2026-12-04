#!/bin/sh
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
project_dir=$(dirname -- "$script_dir")
install_dir=${SECRET_BRIDGE_INSTALL_DIR:-"$HOME/.local/bin"}
installed="$install_dir/secret-bridge-mcp"

# Build into the project target directory explicitly, so a CARGO_TARGET_DIR or build.target-dir
# setting cannot leave a stale binary at the path copied below.
cargo build --release --locked --manifest-path "$project_dir/Cargo.toml" --target-dir "$project_dir/target"
mkdir -p "$install_dir"
if [ -L "$installed" ]; then
    echo "Refusing to replace a symlink at $installed" >&2
    exit 1
fi
staging_dir=$(mktemp -d "$install_dir/.secretbridge-install.XXXXXX")
trap 'rm -rf "$staging_dir"' EXIT
trap 'exit 1' HUP INT TERM
staged="$staging_dir/secret-bridge-mcp"
cp "$project_dir/target/release/secret-bridge-mcp" "$staged"
chmod 755 "$staged"

if [ "$(uname -s)" = Darwin ]; then
    signing_identity=${SECRET_BRIDGE_SIGNING_IDENTITY:-}
    signing_identifier=dev.secretbridge.mcp
    previous_requirement=

    if [ -f "$installed" ] &&
        ! previous_signature=$(LC_ALL=C /usr/bin/codesign --display --verbose=1 \
            --extract-certificates="$staging_dir/cert-" "$installed" 2>&1); then
        case "$previous_signature" in
            *": code object is not signed at all") ;;
            *)
                printf '%s\n' "$previous_signature" >&2
                echo "Could not inspect the installed SecretBridge signature. The installed copy was kept." >&2
                exit 1
                ;;
        esac
    fi
    if [ -f "$staging_dir/cert-0" ]; then
        previous_requirement=$(/usr/bin/codesign --display -r- "$installed" 2>/dev/null)
        previous_requirement=$(printf '%s\n' "$previous_requirement" | sed -n 's/^[# ]*designated => //p')
        signing_identifier=$(printf '%s\n' "$previous_signature" | sed -n 's/^Identifier=//p')
        if [ -z "$previous_requirement" ] || [ -z "$signing_identifier" ]; then
            echo "Could not read the installed SecretBridge signing identity. The installed copy was kept." >&2
            exit 1
        fi
        if [ -z "$signing_identity" ]; then
            fingerprint=$(/usr/bin/shasum -a 1 < "$staging_dir/cert-0")
            signing_identity=${fingerprint%% *}
        fi
    fi

    if [ "$signing_identity" = "-" ]; then
        echo "Use a Keychain code-signing identity to preserve Keychain approval." >&2
        exit 1
    fi
    if [ -n "$signing_identity" ]; then
        set -- --force --sign "$signing_identity" --identifier "$signing_identifier" --timestamp=none
        if [ -n "$previous_requirement" ]; then
            set -- "$@" --requirements "=designated => $previous_requirement"
        fi
        if ! /usr/bin/codesign "$@" "$staged" || ! /usr/bin/codesign --verify --strict "$staged"; then
            echo "Could not sign this update with the required identity. The installed copy was kept." >&2
            exit 1
        fi
    fi
fi

mv -f "$staged" "$installed"
echo "Installed SecretBridge at $installed"
echo "After registering the MCP, enable automatic credential routing: sh \"$script_dir/enable-defaults.sh\" both"
