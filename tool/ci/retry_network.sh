#!/bin/sh
# Runs a command and runs it again if it failed on a network or repository
# error.
#
# Usage: retry_network.sh <command> [argument...]
#
# A Gradle build downloads from Maven Central and the Gradle plugin portal.
# flutter build retries such a build itself after 100 milliseconds, which is
# too soon when a repository answers 429 Too Many Requests. This script runs
# the whole command up to three times. It waits 60 seconds before the second
# attempt and 120 seconds before the third. RETRY_NETWORK_DELAY overrides the
# first wait in seconds and the second is twice that.
#
# Waiting does not help while a repository keeps refusing the runner. Maven
# Central has answered 429 through all three attempts, also for files asked
# from the plugin portal, which redirects there. maven-mirror.init.gradle
# therefore sends Gradle to a Maven Central mirror first.
#
# A failure without one of the messages below, such as a compile error, is
# returned at once. The exit status is that of the last attempt.

set -u

max_attempts=3
delay=${RETRY_NETWORK_DELAY:-60}

usage() {
  echo "usage: $0 <command> [argument...]" >&2
  exit 64
}

[ "$#" -gt 0 ] || usage
case $delay in
  *[!0-9]* | 0?*) usage ;;
esac

# What Gradle and its wrapper print when a download fails for a reason that
# can pass.
status_code='(429|500|502|503|504)'
cause='(Connection reset|Read timed out|Connect timed out|Connection timed out|Remote host terminated the handshake)'
network_error="Received status code $status_code from server"
network_error="$network_error|Server returned HTTP response code: $status_code "
network_error="$network_error|Could not (GET|HEAD) 'https?://"
network_error="$network_error|(> |javax?\\.[A-Za-z.]+Exception: )$cause"
network_error="$network_error|java\\.net\\.UnknownHostException"
network_error="$network_error|Downloading from https?://[^ ]+ failed: timeout"

# A repository that refuses a request gives the same answer every time. Such a
# line does not count, although it also says Could not GET.
refused='Received status code (400|401|403|404|405|410) '

failed_on_the_network() {
  # -a keeps grep printing lines if the output has bytes it takes for binary.
  grep -avE "$refused" "$1" | grep -qE "$network_error"
}

log=$(mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/retry-network.XXXXXX") || exit 1
trap 'rm -f "$log" "$log.status"' EXIT

attempt=1
while :; do
  # The status goes through a file. A pipeline only reports the status of tee.
  {
    "$@" 2>&1
    echo "$?" > "$log.status"
  } | tee "$log"
  status=$(cat "$log.status") || status=1
  if [ "$status" = 0 ]; then
    exit 0
  fi
  if [ "$attempt" -ge "$max_attempts" ] || ! failed_on_the_network "$log"; then
    exit "$status"
  fi
  pause=$((delay * attempt))
  echo "::warning::Attempt $attempt of $max_attempts failed on a network error. Retrying in $pause seconds."
  sleep "$pause"
  attempt=$((attempt + 1))
done
