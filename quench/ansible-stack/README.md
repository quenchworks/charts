# Quenchworks Ansible Stack

[Semaphore UI](https://semaphoreui.com) with single sign-on, connected after one install: run Ansible playbooks, OpenTofu and shell
scripts from the browser, from your own Git repositories, by hand or on a schedule, with the output of every run kept. People sign in
with the accounts of a [Keycloak](https://www.keycloak.org) that comes along. Keycloak has its own PostgreSQL.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  ansible:
    host: ansible.example.com
    signInHost: login.example.com
    email: you@example.com
    firstname: Your
    lastname: Name
ingress:
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
```

```bash
helm install ops oci://ghcr.io/quenchworks/charts/ansible-stack -n ansible --create-namespace -f values.yaml
kubectl get secret -n ansible ansible-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://ansible.example.com`, press **Keycloak**, and sign in with your address and that
password. Keycloak asks for a new one right away. You are an admin of Semaphore.

Without cert-manager, leave out its annotation and put your certificate into the Secret `ansible-tls` (`ingress.tlsSecretName`).

## Run the first playbook

Make a project, then in it: a key for your Git server and one for your machines (**Key Store**), the repository, an inventory, and a task
template that names the playbook. The Pod needs a way to your machines, SSH goes out from the cluster.

**Host keys:** Semaphore starts Ansible with `ANSIBLE_HOST_KEY_CHECKING=False`, and does not check the host key of a Git server either.
Whoever can stand between the cluster and a machine can pose as that machine. Keep that path inside your own network or a VPN.

The image has Ansible with its collections, OpenTofu, bash, rsync and Git. It has no `terraform`: choose an OpenTofu template.
Keep the state of OpenTofu in a [remote backend](https://opentofu.org/docs/language/settings/backends/configuration/), because the
checkout of a repository is gone after a restart.

## Add people

Add people in Keycloak, in the realm `ansible`: `https://login.example.com/admin/master/console/#/ansible/users`. The admin of Keycloak is
`admin`, with this password:

```bash
kubectl get secret -n ansible ops-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

Semaphore makes the account at the first sign-in. A new person sees no project until you add them: open the project, **Team**. A **Task
Runner** starts tasks and changes nothing.

**Somebody who leaves:** switch the account off in Keycloak, and delete the person in Semaphore. Without the second step an API token of
that person goes on working, and so does an open session.

## When Keycloak does not answer

Semaphore starts without Keycloak, and has an account `admin` of its own. No account from Keycloak can take it over, and nobody in
Keycloak can have the username `admin` in Semaphore. Its password:

```bash
kubectl get secret -n ansible ops-semaphore -o jsonpath='{.data.admin-password}' | base64 -d
```

## Settings

| Key | Default | What it does |
|---|---|---|
| `global.ansible.host` | `""` | The address of Semaphore. Required |
| `global.ansible.signInHost` | `""` | The address of Keycloak. Required |
| `global.ansible.email` | `""` | The first person, who is an admin of Semaphore. Required |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `semaphore.settings.*` | | More [settings of Semaphore](https://docs.semaphoreui.com/administration-guide/configuration/), as environment variables |
| `semaphore.*` | | Values of the [Semaphore chart](https://quench-works.com/charts/semaphore/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**To change an address later,** change it in the values and also in Keycloak, in the client `semaphore`: Keycloak reads the realm of
this chart at the first start only, so that it never overwrites your people.
After a new sign-in address, restart Keycloak, which does not do that by itself: `kubectl rollout restart -n ansible deployment/ops-keycloak`.

## Back up

Two things belong together: the volume `ops-semaphore` with the projects and the history, and the database `ansible-stack-keycloak-db` with
the accounts. Keep the Secrets of the namespace too. Without `ops-semaphore` nobody can read the keys that are stored in Semaphore.
