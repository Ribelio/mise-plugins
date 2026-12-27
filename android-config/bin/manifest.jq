# mise's changes, [{key, to}, …], as a nix-android manifest that declares only those.
def setting($key):
  if type == "boolean" then (if . then "1" else "0" end)
  elif type == "number" then tostring
  elif type == "string" then .
  else error("\($key) must be true, false, a number or text") end;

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
  | if $family == "settings" then
      ($rest | split(".")[0]) as $ns
      | .android.settings[$ns][$rest | ltrimstr($ns + ".")] = ($to | setting($key))
    elif $family == "roles" then .android.roles[$rest] = $to
    elif $family == "permissions" then
      .android.permissions[$to] |= (. // {grant: [], revoke: [], flags: {}})
      | .android.permissions[$to].grant += ["android.permission.\($rest | split(".")[0])"]
    elif $family == "off" then .android.disabled += [$to]
    elif $family == "keep-on" or $family == "private-space-off" then . # config.sh writes these
    else error("unknown key \($key)") end)
