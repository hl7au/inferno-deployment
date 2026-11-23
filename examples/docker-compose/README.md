# Inferno with Docker Compose

Runs the whole stack on one machine or VM: the Inferno web app, the Sidekiq worker, the HL7
validator-wrapper, Redis and PostgreSQL. It uses the same images and environment as the
Kubernetes chart, so it is also a quick way to reproduce a chart deployment locally.

```bash
cd examples/docker-compose
cp .env.example .env        # optional
docker compose up -d
docker compose ps           # web turns healthy once the test kits have loaded
open http://localhost:4567
```

Startup order: `postgres` (healthy) then `migrate` (runs `rake db:migrate` and exits), then
`web` and `worker`. `validator-volumes` hands the validator's cache volumes to its uid 1000
before `validator-api` starts.

## Settings

| Variable | Default | Notes |
|---|---|---|
| `INFERNO_IMAGE` | `ghcr.io/hl7au/au-fhir-inferno:v1.2.2` | any au-fhir-inferno release |
| `INFERNO_HOST` | `http://localhost:4567` | must be the address you browse to: Inferno redirects there after creating a session |
| `INFERNO_PUBLISH_PORT` | `4567` | host port; change `INFERNO_HOST` with it |
| `TX_SERVER_URL` | `https://tx.dev.hl7.org.au/fhir` | terminology server |
| `POSTGRES_PASSWORD` | `password` | change it for anything shared |
| `VALIDATOR_IMAGE` | `markiantorno/validator-wrapper:1.0.78` | held at 1.0.78, see [docs/operations.md](../../docs/operations.md) |
| `VALIDATOR_JAVA_OPTS` | `-Xmx3g` | sized for two resident engines |

Memory: plan for about 8 GB free (validator 4 GB, worker 2 GB, web 1.5 GB). The images are
amd64 only; on Apple silicon they run under emulation, which slows the first boot.

## Behind a reverse proxy on a VM

Publish `web` on a local port, terminate TLS in the proxy, route `/` to `web:4567`, and set
`INFERNO_HOST` to the public `https://` origin. Do not expose `validator-api`, `redis` or
`postgres`.

## Reset

```bash
docker compose down        # keeps data
docker compose down -v     # also deletes the database, the queue and the validator caches
```
