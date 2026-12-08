#!/usr/bin/env bash
# Signs build/LinUI.app (or the bundle given as $1) so the keychain trusts
# every rebuild the same way. Called by Scripts/build.sh. macOS only.
#
# 1. An Apple Development identity of team W363QN58YY plus a macOS
#    development provisioning profile for the bundle ID: signed with
#    that app's allowed entitlements, the
#    profile embedded. The app gets the keychain access group
#    W363QN58YY.com.pmdroid.linui and keeps sign-ins in the data protection
#    keychain, which never shows a keychain password prompt.
# 2. The identity without a profile: signed without entitlements (macOS
#    kills an app whose restricted entitlements no profile allows). Sign-ins
#    stay in the login keychain. Every build has the same designated
#    requirement (bundle ID + team), so Always Allow lasts across rebuilds.
# 3. No identity: signed ad hoc. The only identity is the code hash, which
#    every rebuild changes, so the keychain prompt comes back after each one.
#
# Overrides: LINUI_CODESIGN_IDENTITY and a per-app provisioning profile
# (LINUI_PROVISIONING_PROFILE or LINUI_AGENTS_PROVISIONING_PROFILE).
# Otherwise profiles are looked up in Config and Xcode's profile folders.
set -euo pipefail

cd "$(dirname "$0")/.."

app="${1:-build/LinUI.app}"
team_id="W363QN58YY"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${app}/Contents/Info.plist")"
app_id="${team_id}.${bundle_id}"
access_group="${team_id}.com.pmdroid.linui"
case "${bundle_id}" in
  com.pmdroid.linui)
    target=LinUI
    profile_override="${LINUI_PROVISIONING_PROFILE:-}"
    profile_variable=LINUI_PROVISIONING_PROFILE
    ;;
  com.pmdroid.linui.agents)
    target=LinUIAgents
    profile_override="${LINUI_AGENTS_PROVISIONING_PROFILE:-}"
    profile_variable=LINUI_AGENTS_PROVISIONING_PROFILE
    ;;
  *)
    echo "Unknown app bundle ID: ${bundle_id}" >&2
    exit 1
    ;;
esac
entitlements="App/${target}.entitlements"

work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

warn() {
  printf 'warning: %s\n' "$*" >&2
}

# The SHA-1 of the first valid "Apple Development" identity whose
# certificate belongs to the team (its subject OU is the team ID; the ID in
# the name's parentheses is the person's, not the team's).
find_identity() {
  local hash team
  while read -r hash; do
    team="$(identity_team "${hash}")"
    if [[ "${team}" == "${team_id}" ]]; then
      echo "${hash}"
      return 0
    fi
  done < <(security find-identity -v -p codesigning 2>/dev/null | awk '/"Apple Development: / { print $2 }')
  return 1
}

identity_team() {
  security find-certificate -a -Z -p 2>/dev/null \
    | awk -v want="$1" '
        /^SHA-1 hash:/ { hash = $3; next }
        /-----BEGIN CERTIFICATE-----/ { capture = (hash == want) }
        capture { print }
        /-----END CERTIFICATE-----/ { if (capture) exit }
      ' \
    | openssl x509 -noout -subject 2>/dev/null \
    | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p'
}

identity_name() {
  security find-identity -v -p codesigning 2>/dev/null \
    | awk -v want="$1" '$2 == want { sub(/^[^"]*"/, ""); sub(/"$/, ""); print; exit }' || true
}

# This Mac's ID as development profiles list it.
this_mac() {
  system_profiler SPHardwareDataType 2>/dev/null \
    | awk -F': ' '/Provisioning UDID|Hardware UUID/ { print $2 }'
}

# Whether the profile at $1 is a current macOS development profile for the
# app that includes the identity $2 and this Mac. Leaves the decoded
# profile in ${work}/profile.plist.
profile_fits() {
  local profile="$1" identity="$2" plist="${work}/profile.plist"
  security cms -D -i "${profile}" -o "${plist}" 2>/dev/null || return 1
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.application-identifier' "${plist}" 2>/dev/null)" == "${app_id}" ]] \
    || return 1
  /usr/libexec/PlistBuddy -c 'Print :Entitlements:keychain-access-groups' "${plist}" 2>/dev/null \
    | sed 's/^ *//' \
    | grep -Fx -e "${team_id}.*" -e "${access_group}" >/dev/null || return 1
  local expires now
  expires="$(plutil -extract ExpirationDate raw -o - "${plist}" 2>/dev/null)" || return 1
  now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  [[ "${expires}" > "${now}" ]] || return 1
  local index=0 cert found=""
  while cert="$(plutil -extract "DeveloperCertificates.${index}" raw -o - "${plist}" 2>/dev/null)"; do
    if [[ "$(printf '%s' "${cert}" | base64 -D | shasum -a 1 | awk '{ print toupper($1) }')" == "${identity}" ]]; then
      found=1
      break
    fi
    index=$((index + 1))
  done
  [[ -n "${found}" ]] || return 1
  if [[ "$(plutil -extract ProvisionsAllDevices raw -o - "${plist}" 2>/dev/null)" == "true" ]]; then
    return 0
  fi
  local devices mac
  devices="$(plutil -extract ProvisionedDevices xml1 -o - "${plist}" 2>/dev/null)" || return 1
  while read -r mac; do
    if [[ -n "${mac}" ]] && grep -q "<string>${mac}</string>" <<<"${devices}"; then
      return 0
    fi
  done < <(this_mac)
  return 1
}

find_profile() {
  local identity="$1" candidate
  local candidates=()
  if [[ -n "${profile_override}" ]]; then
    candidates+=("${profile_override}")
  else
    candidates+=("Config/${target}.provisionprofile")
    shopt -s nullglob
    candidates+=(
      "${HOME}/Library/Developer/Xcode/UserData/Provisioning Profiles/"*.provisionprofile
      "${HOME}/Library/MobileDevice/Provisioning Profiles/"*.provisionprofile
    )
    shopt -u nullglob
  fi
  for candidate in "${candidates[@]}"; do
    if [[ -f "${candidate}" ]] && profile_fits "${candidate}" "${identity}"; then
      echo "${candidate}"
      return 0
    fi
  done
  return 1
}

# Writes the entitlements to sign with: App/LinUI.entitlements without the
# keys the profile doesn't allow (the associated domain, until the App ID
# has it).
allowed_entitlements() {
  local out="$1" key
  cp "${entitlements}" "${out}"
  while read -r key; do
    if ! /usr/libexec/PlistBuddy -c "Print :Entitlements:${key}" "${work}/profile.plist" >/dev/null 2>&1; then
      /usr/libexec/PlistBuddy -c "Delete :${key}" "${out}"
      warn "the provisioning profile doesn't allow ${key}; signing without it."
    fi
  done < <(/usr/libexec/PlistBuddy -c Print "${entitlements}" | awk '/^    [^ }]/ { sub(/^    /, ""); sub(/ = .*/, ""); print }')
}

sign_ad_hoc() {
  codesign --force --sign - "${app}"
  warn "no Apple Development identity for team ${team_id} found, so ${app} is signed ad hoc."
  warn "macOS will ask for the keychain password again after the next rebuild."
  warn "Install the certificate (Xcode > Settings > Accounts > Manage Certificates > +, then"
  warn "check with \`security find-identity -v -p codesigning\`). See README > Keychain."
}

if [[ -n "${LINUI_CODESIGN_IDENTITY:-}" ]]; then
  identity="${LINUI_CODESIGN_IDENTITY}"
elif ! identity="$(find_identity)"; then
  sign_ad_hoc
  exit 0
fi
name="$(identity_name "${identity}")"
name="${name:-${identity}}"

rm -f "${app}/Contents/embedded.provisionprofile"
if profile="$(find_profile "${identity}")"; then
  cp "${profile}" "${app}/Contents/embedded.provisionprofile"
  allowed_entitlements "${work}/LinUI.entitlements"
  codesign --force --timestamp=none --sign "${identity}" --entitlements "${work}/LinUI.entitlements" "${app}"
  echo "Signed with ${name} and the profile ${profile}."
  echo "Sign-ins use the data protection keychain (access group ${access_group}): no keychain prompts."
else
  codesign --force --timestamp=none --sign "${identity}" "${app}"
  echo "Signed with ${name}."
  warn "no macOS development provisioning profile for ${app_id} that includes this certificate and this Mac,"
  warn "so the app has no keychain access group and keeps sign-ins in the login keychain."
  warn "macOS asks once per launch until you choose Always Allow, which then lasts across rebuilds."
  warn "Set ${profile_variable} or save the profile as Config/${target}.provisionprofile. See README > Keychain."
fi
codesign --verify --strict "${app}"
