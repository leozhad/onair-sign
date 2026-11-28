#!/bin/sh
# Downloads the IAM Roles Anywhere credential helper for Apple silicon and checks its SHA256
# against the value AWS publishes at
# https://docs.aws.amazon.com/rolesanywhere/latest/userguide/credential-helper.html
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
VERSION=1.8.6
SHA=56ee7a162249d0c2427e754ebcd6c9e5d672dc8b6a89623d67cfd4fd970e243c
curl -sSfL -o "$HERE/aws_signing_helper" \
  "https://rolesanywhere.amazonaws.com/releases/$VERSION/Aarch64/MacOS/Sonoma/aws_signing_helper"
echo "$SHA  $HERE/aws_signing_helper" | shasum -a 256 -c -
chmod 755 "$HERE/aws_signing_helper"
"$HERE/aws_signing_helper" version
