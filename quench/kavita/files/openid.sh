# Run by the init container "openid" at every start: writes the provider into appsettings.json, the only place from which
# Kavita reads it, and leaves everything else in the file alone.
set -e
f=/kavita/config/appsettings.json
[ -s "$f" ] || cp /kavita/appsettings-init.json "$f"
[ "$(sed 1q "$f" | tr -d '\357\273\277\r')" = "{" ] || { echo "$f is not laid out as Kavita writes it"; exit 1; }
esc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
export BLOCK="  \"OpenIdConnectSettings\": {
    \"Authority\": \"$(esc "$OPENID_SERVER_URL")\",
    \"ClientId\": \"$(esc "$OPENID_CLIENT_ID")\",
    \"Secret\": \"$(esc "$OPENID_CLIENT_SECRET")\",
    \"CustomScopes\": []
  },"
umask 077
awk '/^  "OpenIdConnectSettings": \{/ { skip = 1 }
  skip { if (/^  \}/) skip = 0; next }
  { t = t $0 "\n" }
  NR == 1 { t = t ENVIRON["BLOCK"] "\n" }
  END { sub(/,[ \r\n]*\}[ \r\n]*$/, "\n}\n", t); printf "%s", t }' "$f" > "$f.new"
mv "$f.new" "$f"
echo "sign-in with $OPENID_SERVER_URL is set up"
