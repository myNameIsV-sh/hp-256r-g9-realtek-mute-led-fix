#!/usr/bin/env bash
# Acceptance test for HP 256R 15.6 inch G9 Notebook PC mute LED (F6 or Fn + F6).
# Target codec: Realtek ALC236 (Vendor Id: 0x10ec0236, Subsystem Id: 0x103c8d67).
# Side effect: briefly toggles @DEFAULT_AUDIO_SINK@ mute state (0 -> 1 -> 0) and
# restores the initial mute state on exit.
# Note: must run inside the active user session (PipeWire/WirePlumber); do NOT
# run with sudo, as root normally cannot access the user's audio session.

set -euo pipefail

readonly SKIP_CODE=77
readonly EXPECTED_VENDOR_ID="0x10ec0236"
readonly EXPECTED_SUBSYSTEM_ID="0x103c8d67"
readonly NODE_ID="0x1a"

readonly MUTE_LED_BRIGHTNESS_FILE="/sys/class/leds/hda::mute/brightness"
readonly MICMUTE_LED_DIR="/sys/class/leds/hda::micmute"
readonly CODEC_FILE="/proc/asound/card0/codec#0"

INITIAL_MUTE=""

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

skip() {
    echo "SKIP: $*" >&2
    exit "$SKIP_CODE"
}

cleanup() {
    if [[ -n "$INITIAL_MUTE" ]]; then
        wpctl set-mute @DEFAULT_AUDIO_SINK@ "$INITIAL_MUTE" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT

get_node_pinctls() {
    awk -v node="$NODE_ID" '
        $0 ~ ("^Node " node " ") { in_node = 1; next }
        /^Node 0x/                { in_node = 0 }
        in_node && /Pin-ctls:/    { print; exit }
    ' "$CODEC_FILE"
}

assert_sink_mute_state() {
    local expected_mute="$1"
    local volume_info

    volume_info="$(wpctl get-volume @DEFAULT_AUDIO_SINK@)"
    if [[ "$expected_mute" == "1" && "$volume_info" != *"[MUTED]"* ]]; then
        fail "sink did not enter MUTED state ($volume_info)"
    fi
    if [[ "$expected_mute" == "0" && "$volume_info" == *"[MUTED]"* ]]; then
        fail "sink remained in MUTED state ($volume_info)"
    fi
}

assert_led_state() {
    local expected_brightness="$1" expected_vref="$2"
    local actual_brightness actual_pinctls failed=0

    actual_brightness="$(cat "$MUTE_LED_BRIGHTNESS_FILE")"
    actual_pinctls="$(get_node_pinctls)"

    if [[ "$actual_brightness" != "$expected_brightness" ]]; then
        echo "FAIL: expected brightness=$expected_brightness, got '$actual_brightness'" >&2
        failed=1
    fi

    if [[ "$actual_pinctls" != *"$expected_vref"* ]]; then
        echo "FAIL: expected Node $NODE_ID Pin-ctls to contain '$expected_vref', got '$actual_pinctls'" >&2
        failed=1
    fi

    (( failed == 0 ))
}

run_scenario() {
    local name="$1" mute="$2" brightness="$3" vref="$4"

    wpctl set-mute @DEFAULT_AUDIO_SINK@ "$mute"
    sleep 0.2
    assert_sink_mute_state "$mute"
    assert_led_state "$brightness" "$vref" || fail "scenario: $name"
    echo "PASS: $name (brightness=$brightness, Node $NODE_ID=$vref)"
}

echo "=== Arrange ==="
[[ "$EUID" -ne 0 ]] || skip "run as the active desktop user, not root/sudo"
command -v wpctl >/dev/null 2>&1 || skip "wpctl not found"
[[ -r "$CODEC_FILE" ]] || skip "$CODEC_FILE not readable"

grep -qx "Vendor Id: $EXPECTED_VENDOR_ID" "$CODEC_FILE" \
    || skip "unsupported codec (expected Vendor Id: $EXPECTED_VENDOR_ID)"
grep -qx "Subsystem Id: $EXPECTED_SUBSYSTEM_ID" "$CODEC_FILE" \
    || skip "unsupported hardware (expected Subsystem Id: $EXPECTED_SUBSYSTEM_ID)"

[[ -r "$MUTE_LED_BRIGHTNESS_FILE" ]] || fail "$MUTE_LED_BRIGHTNESS_FILE not readable"
[[ ! -e "$MICMUTE_LED_DIR" ]] || fail "unexpected $MICMUTE_LED_DIR exists (regression)"
[[ -n "$(get_node_pinctls)" ]] || fail "Pin-ctls for Node $NODE_ID not found in $CODEC_FILE"

volume="$(wpctl get-volume @DEFAULT_AUDIO_SINK@)" \
    || skip "unable to query @DEFAULT_AUDIO_SINK@ (missing active PipeWire session?)"

if [[ "$volume" == *"[MUTED]"* ]]; then
    INITIAL_MUTE=1
else
    INITIAL_MUTE=0
fi
echo "Preconditions OK (initial mute state: $INITIAL_MUTE)"

echo "=== Act & Assert ==="
run_scenario "Unmuted (LED off)"       0 0 VREF_HIZ
run_scenario "Muted (LED on)"          1 1 VREF_80
run_scenario "Unmuted again (LED off)" 0 0 VREF_HIZ

echo "ALL TESTS PASSED"
