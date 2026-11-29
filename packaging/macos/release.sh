#!/usr/bin/env bash
# Release Summon.app: Developer ID signed (hardened runtime), notarized by Apple, ticket stapled,
# checked by Gatekeeper, zipped for publishing.
#
#   release.sh all      build, submit, wait up to SUMMON_NOTARY_WAIT, then finish
#   release.sh finish   staple and zip the submitted app once Apple has accepted it
#
# `all` records what it submitted (version, code hash, signing identity, submission id) in
# dist/notarize.env. `finish` refuses an app or version that no longer matches that record, or
# a submission Apple has not accepted, so a later build or version bump can never be stapled
# and published under the wrong name.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
IDENTITY="${SUMMON_RELEASE_IDENTITY:?set SUMMON_RELEASE_IDENTITY}"
PROFILE="${SUMMON_NOTARY_PROFILE:?set SUMMON_NOTARY_PROFILE}"
WAIT="${SUMMON_NOTARY_WAIT:-30m}"
APP="dist/Summon.app"
RECORD="dist/notarize.env"
VERSION="$(tr -d '[:space:]' < VERSION)"

# The app's code hash, which notarization tickets are bound to; fails unless it is one hex value.
cdhash() {
	local hash
	hash="$(codesign -dv --verbose=4 "$APP" 2>&1 | awk -F= '/^CDHash=/{print $2}')"
	[[ "$hash" =~ ^[0-9a-f]{40,64}$ ]] || { echo "release: could not read the code hash of $APP" >&2; return 1; }
	printf '%s\n' "$hash"
}

# Asks Apple for a submission's status; prints Accepted, In Progress, Invalid or Rejected.
notary_status() {
	local out
	if ! out="$(xcrun notarytool info "$1" --keychain-profile "$PROFILE" 2>&1)"; then
		echo "release: could not read submission $1 from Apple: $out" >&2
		return 1
	fi
	awk -F': ' '/^ *status:/{print $2; exit}' <<<"$out"
}

finish() {
	[ -f "$RECORD" ] || { echo "release: no $RECORD; run make release first" >&2; exit 1; }
	# shellcheck source=/dev/null
	. "$RECORD"
	for field in SUBMITTED_VERSION SUBMITTED_CDHASH SUBMITTED_IDENTITY SUBMISSION_ID; do
		[ -n "${!field:-}" ] || { echo "release: $RECORD has no $field; run make release again" >&2; exit 1; }
	done
	[ "$IDENTITY" = "$SUBMITTED_IDENTITY" ] || {
		echo "release: the app was signed as '$SUBMITTED_IDENTITY', not '$IDENTITY'; run make release again" >&2; exit 1; }
	[ "$VERSION" = "$SUBMITTED_VERSION" ] || {
		echo "release: VERSION is $VERSION but $SUBMITTED_VERSION was submitted; run make release again" >&2; exit 1; }
	CURRENT="$(cdhash)" || exit 1
	[ "$CURRENT" = "$SUBMITTED_CDHASH" ] || {
		echo "release: $APP is not the app that was submitted (code hash changed); run make release again" >&2; exit 1; }
	STATUS="$(notary_status "$SUBMISSION_ID")" || exit 1
	case "$STATUS" in
		Accepted) ;;
		"In Progress") echo "release: Apple is still checking submission $SUBMISSION_ID; run make release-finish later" >&2; exit 1 ;;
		*) echo "release: Apple marked submission $SUBMISSION_ID '${STATUS:-unknown}'; read 'xcrun notarytool log $SUBMISSION_ID --keychain-profile $PROFILE', fix, and run make release again" >&2; exit 1 ;;
	esac
	rm -f "dist/Summon-${VERSION}-notarize.zip" "dist/Summon-${VERSION}.zip"
	xcrun stapler staple "$APP"
	xcrun stapler validate "$APP"
	spctl --assess --type execute --verbose=2 "$APP"
	( cd dist && ditto -c -k --keepParent Summon.app "Summon-${VERSION}.zip" )
	shasum -a 256 "dist/Summon-${VERSION}.zip"
	echo "release: notarized artifact dist/Summon-${VERSION}.zip (submission $SUBMISSION_ID)"
}

submit() {
	# Forget any earlier submission first, so a failed build can never leave an old app finishable.
	rm -f "$RECORD"
	SUMMON_SIGN_IDENTITY="$IDENTITY" bash packaging/macos/build-app.sh
	SUBMIT="dist/Summon-${VERSION}-notarize.zip"
	rm -f "$SUBMIT" "dist/Summon-${VERSION}.zip"
	HASH="$(cdhash)" || exit 1
	( cd dist && ditto -c -k --keepParent Summon.app "$(basename "$SUBMIT")" )
	LOG="dist/notarize.log"
	set +e
	xcrun notarytool submit "$SUBMIT" --keychain-profile "$PROFILE" --wait --timeout "$WAIT" 2>&1 | tee "$LOG"
	set -e
	ID="$(awk '/^ *id: /{print $2; exit}' "$LOG")"
	[ -n "$ID" ] || { echo "release: the upload failed; see $LOG" >&2; exit 1; }
	printf 'SUBMITTED_VERSION=%s\nSUBMITTED_CDHASH=%s\nSUBMITTED_IDENTITY=%q\nSUBMISSION_ID=%s\n' \
		"$VERSION" "$HASH" "$IDENTITY" "$ID" > "$RECORD"
	if grep -q -E "status: (Invalid|Rejected)" "$LOG"; then
		echo "release: Apple refused submission $ID; read 'xcrun notarytool log $ID --keychain-profile $PROFILE'" >&2
		exit 1
	fi
	if ! grep -q "status: Accepted" "$LOG"; then
		echo "release: Apple has not accepted submission $ID yet ($LOG)." >&2
		echo "release: when 'xcrun notarytool info $ID --keychain-profile $PROFILE' says Accepted, run make release-finish" >&2
		exit 1
	fi
	finish
}

case "${1:-}" in
	all) submit ;;
	finish) finish ;;
	*) echo "usage: release.sh all|finish" >&2; exit 2 ;;
esac
