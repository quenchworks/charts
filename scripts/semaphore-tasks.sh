# Sourced by the gates of semaphore and ansible-stack: Semaphore runs a playbook, a Bash script that gets a stored secret, and an
# OpenTofu configuration, all from a Git repository. Needs $r (release), $w (address), $tmp, fail, and
# does <status> <who> <curl arguments>, which leaves the answer in $tmp/r.
# a Git repository with one task of each kind, on the volume so that it is still there after the restart
kubectl exec -i deployment/$r-semaphore -c semaphore -- sh -e <<'S'
mkdir -p /var/lib/semaphore/gate/tofu; cd /var/lib/semaphore/gate
cat > site.yml <<'Y'
- hosts: all
  tasks:
    - ansible.builtin.set_fact: { sum: "{{ 40 + 2 }}" }
    - ansible.builtin.debug: { msg: "playbook says {{ sum }}" }
Y
printf '%s\n' 'set -euo pipefail; words=(bash says)' '[[ "$GATE_SECRET" = open-sesame ]]; echo "${words[@]} the secret arrived"' > hello.sh
echo 'resource "terraform_data" "x" { input = "made" }' > tofu/main.tf
git init -q -b main; git add .; git -c user.name=gate -c user.email=gate@example.com commit -qm gate
S
make() { does 201 first -d "$2" "$w/api/$1" >&2; jq .id "$tmp/r"; }
prj="$(make projects '{"name":"Servers"}')"; p=project/$prj
none="$(make $p/keys "{\"name\":\"no key\",\"type\":\"none\",\"project_id\":$prj}")"
repo="$(make $p/repositories "{\"name\":\"gate\",\"project_id\":$prj,\"git_url\":\"file:///var/lib/semaphore/gate\",\"git_branch\":\"main\",\"ssh_key_id\":$none}")"
inv="$(make $p/inventory "{\"name\":\"here\",\"project_id\":$prj,\"type\":\"static\",\"inventory\":\"localhost ansible_connection=local\",\"ssh_key_id\":$none}")"
env="$(make $p/environment "{\"name\":\"gate\",\"project_id\":$prj,\"json\":\"{}\",\"env\":\"{}\",\"secrets\":[{\"name\":\"GATE_SECRET\",\"secret\":\"open-sesame\",\"type\":\"env\",\"operation\":\"create\"}]}")"
template() { make $p/templates "{\"name\":\"$1\",\"project_id\":$prj,\"repository_id\":$repo,\"environment_id\":$env,\"app\":\"$1\",\"playbook\":\"$2\",\"type\":\"\"${3:-}}"; }
play="$(template ansible site.yml ",\"inventory_id\":$inv")"; script="$(template bash hello.sh)"; tofu="$(template tofu tofu)"
# ran <who> <template> <text in the output>
ran() {
  local id st i; does 201 "$1" -d "{\"template_id\":$2,\"project_id\":$prj}" $w/api/$p/tasks; id="$(jq .id "$tmp/r")"
  for i in $(seq 1 90); do does 200 "$1" $w/api/$p/tasks/$id; st="$(jq -r .status "$tmp/r")"
    case "$st" in success|error|stopped) break ;; waiting_confirmation) does 204 "$1" -X POST $w/api/$p/tasks/$id/confirm ;; esac; sleep 2; done
  does 200 "$1" $w/api/$p/tasks/$id/raw_output
  [ "$st" = success ] && grep -F "$3" "$tmp/r" >/dev/null || fail "task of template $2: $st, no \"$3\": $(tail -c 1500 "$tmp/r")"
}
ran first $play "playbook says 42"
ran first $script "bash says the secret arrived"
ran first $tofu "1 added"
