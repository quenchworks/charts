# Quenchworks reading-stack

A private news reader. Read feeds, get feeds from sites that have none, and keep the articles worth keeping, each part on
a CVE-gated image:

| Component | What it does |
|---|---|
| [Miniflux](https://github.com/miniflux/v2) | the feed reader |
| [RSS-Bridge](https://github.com/RSS-Bridge/rss-bridge) | makes feeds for sites that have none |
| [Readeck](https://codeberg.org/readeck/readeck) | keeps saved articles, with their text and images |
| PostgreSQL | Miniflux's database |

## Install

```sh
helm install read oci://ghcr.io/quenchworks/charts/reading-stack -n read --create-namespace
```

The install notes print the commands to open each app and to read its password.

## Connect the parts

**A site without a feed.** Open RSS-Bridge, pick the site and copy the Atom link. In Miniflux, add a feed with that link,
but start it with `http://read-rss-bridge:8080/`. Under the advanced options, enter RSS-Bridge's user and password.

**Save articles to Readeck.** In Readeck, open your profile and make an API token. In Miniflux, open Settings,
Integrations, Readeck. Turn it on, enter `http://read-readeck:8000` and the token. "Save" on an article now sends it to
Readeck.

## Before you use it

- **Miniflux may contact addresses inside your cluster.** It refuses private addresses by default, and this stack turns
  that off, because RSS-Bridge and Readeck are on one. So every Miniflux user can add a feed that points at another
  service in the cluster. Give accounts only to people you trust with that.
- To keep the default, set `miniflux.extraEnvVars=[]`. RSS-Bridge and Readeck then need public addresses.
- Back up PostgreSQL (feeds and entries) and Readeck's volume (saved articles).
- Setting `miniflux.extraEnvVars` replaces the whole list: keep the two entries from `values.yaml`.

## Values

| Value | Default | Meaning |
|---|---|---|
| `miniflux.extraEnvVars` | two entries | lets Miniflux reach RSS-Bridge and Readeck |
| `miniflux.postgresql.primary.persistence.size` | `8Gi` | the volume for the database |
| `rss-bridge.enabled` | `true` | feeds for sites that have none |
| `rss-bridge.enabledBridges` | `["*"]` | the sites it may make feeds for |
| `readeck.enabled` | `true` | saved articles |
| `readeck.baseURL` | `""` | Readeck's address in the browser |
| `readeck.persistence.size` | `5Gi` | the volume for saved articles |
| `miniflux.*`, `rss-bridge.*`, `readeck.*` | | every value of that component's own chart |

## Release gate

On a kind cluster, Miniflux subscribes to a feed that RSS-Bridge makes. Without the password RSS-Bridge refuses. The test
then makes a token in Readeck, enters it in Miniflux and saves an entry, which arrives in Readeck. After all pods restart,
the feed still updates, and the entry and the saved article are still there.
