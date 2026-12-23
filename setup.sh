#!/bin/bash
# One-time setup: generate a stable machine UUID and a VNC password.
set -eu
cd "$(dirname "$0")"

if [ ! -f product_uuid ]; then
    if [ -r /proc/sys/kernel/random/uuid ]; then
        cat /proc/sys/kernel/random/uuid > product_uuid
    else
        uuidgen > product_uuid
    fi
    echo "Created product_uuid: $(cat product_uuid)"
else
    echo "product_uuid already exists, keeping it."
fi

if [ ! -f .env ]; then
    # VNC passwords are effectively limited to 8 characters.
    pass=$(tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 8)
    printf 'VNC_PASSWORD=%s\n' "$pass" > .env
    chmod 600 .env
    echo "Created .env with VNC password: $pass"
    echo "You can change it in .env (max 8 characters take effect)."
else
    echo ".env already exists, keeping it."
fi

echo
echo "Next: docker compose up -d --build"
