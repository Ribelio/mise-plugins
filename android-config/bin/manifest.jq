# mise's changes, [{key, to}, …], as a nix-android manifest that declares only those.
def setting($key):
  if type == "number" then tostring
  elif type != "string" then error("\($key): Android stores 1 and 0, not true and false")
  elif test("^-?(0|[1-9][0-9]*)([.][0-9]+)?$") then error("\($key): write \(.) without quotes")
  else . end;
def flag($key): if type == "boolean" then . else error("\($key) must be true or false") end;

reduce .[] as $c ({
    manifestVersion: 6,
    device: {name: "phone", user: 0, abi: $abi},
    apps: {managed: [], play: [], attended: [], cleanup: "none", reown: false},
    android: {appLinks: {}, appOps: {}, darkMode: null, dataSaver: {enabled: null},
      deviceidleExempt: [], deviceidleUnexempt: [], disabled: [], doNotDisturb: {mode: null},
      inputMethod: {default: null, enabled: [], disabled: []}, locales: {}, permissions: {},
      roles: {}, settings: {global: {}, secure: {}, system: {}}, suspended: [], unsuspended: []}
  };
  $c.key as $key | $c.to as $to
  | ($key | split(".")[0]) as $family
  | ($key | ltrimstr($family + ".")) as $rest
  | ($rest | split("/")) as [$pkg, $item]
  | if $family == "settings" then
      ($rest | split(".")[0]) as $ns
      | .android.settings[$ns][$rest | ltrimstr($ns + ".")] = ($to | setting($key))
    elif $family == "roles" then .android.roles[$rest] = $to
    elif $family == "permissions" then
      .android.permissions[$pkg] |= (. // {grant: [], revoke: [], flags: {}})
      | .android.permissions[$pkg][if $to | flag($key) then "grant" else "revoke" end] += [$item]
    elif $family == "apps" and $item == "enabled" then
      if $to | flag($key) | not then .android.disabled += [$pkg]
      else error("\($pkg) must stay on, but it is switched off or not installed. This plugin never switches an app on: `adb shell pm enable \($pkg)`") end
    elif $family == "private-space" and $item == "enabled" then # config.sh writes it
      if $to | flag($key) | not then .
      else error("\($pkg) must stay on in the private space, but it is switched off or not installed there. This plugin never switches an app on") end
    else error("unknown key \($key)") end)
