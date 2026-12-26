# DevOps Assessment Task

## Status (be honest, update before sending)
| Part | State |
|---|---|
| App and unit tests | Tested (4 tests pass, lint passes) |
| Health script | Tested on Linux |
| Dockerfile, compose, monitoring | Run on macOS with Docker Desktop, dashboards show data |
| GitHub Actions | Passed on GitHub (deploy skipped, no AWS account) |
| Kubernetes | Written, NOT yet run |
| Terraform and EC2 deploy | Written, NOT tested: I do not have an AWS account |

## Prerequisites
Docker Desktop, Node.js 22, and for Kubernetes: kind and kubectl.

## Run the app
```bash
docker compose up -d --build
curl localhost:8080/
curl localhost:8080/health
curl localhost:8080/metrics
```
Final image size: 166MB.

## Run tests
```bash
npm ci && npm run lint && npm test
```

## Observability
```bash
cp .env.example .env    # change the password
docker compose -f docker-compose.yml -f docker-compose.monitoring.yml up -d --build
for i in $(seq 200); do curl -s localhost:8080/ >/dev/null; curl -s localhost:8080/fail >/dev/null; done
```
Open http://localhost:3000, log in with the values from `.env`, and open Dashboards: Application, Host, Containers.

On macOS, Node Exporter and cAdvisor report the Docker Desktop Linux VM, not the Mac. For cAdvisor, I had to turn off "Use containerd for pulling and storing images" and mount the Docker socket.

![Application](docs/screenshots/application.png)
![Host](docs/screenshots/host.png)
![Containers](docs/screenshots/containers.png)

### Finding the cause of an error spike
1. On the Application dashboard, note when the error rate rose.
2. Check request rate and latency: more traffic, or slower responses?
3. Read the error logs panel for that time range and check route and status.
4. Check the Containers and Host dashboards for CPU, memory or disk pressure.
5. Compare with recent deploys and roll back if a release caused it.

### Alerts
| Alert | Threshold, duration | Reason |
|---|---|---|
| AppDown | scrape fails, 1m | Outage; 1m ignores one missed scrape |
| HighErrorRate | over 5%, 5m | Clearly abnormal; ignores short spikes |
| HostDiskHigh | over 80%, 10m | Disk fills slowly; leaves time to act |
| ContainerMemoryNearLimit | over 90%, 5m | Warns before an out-of-memory kill |

Alerts show in Prometheus. No notification routing is set up.

### Log labels
Only `container`, `level` and `route` are labels. All have few values (unknown paths become `other`). Raw path and duration stay in the log line.

### Mounts and privileges
- Node Exporter: host `/` read-only and host PID namespace, to read host metrics.
- cAdvisor: `/`, `/var/run`, `/sys`, `/var/lib/docker` read-only, to read container stats.
- Alloy: the Docker socket. A `:ro` mount does not restrict the Docker API, so this is a real risk; production should use a socket proxy.

## Health script (Linux only)
```bash
./scripts/system_health.sh --help
./scripts/system_health.sh --cpu 90 --mem 85 --disk 80 --json
# from macOS:
docker run --rm -v "$PWD/scripts:/s:ro" -w /tmp ubuntu:24.04 bash -c 'apt-get update -qq && apt-get install -y -qq procps >/dev/null && /s/system_health.sh --json'
```
Schedule every 5 minutes with the line in `scripts/system_health.cron`.

## Kubernetes
```bash
kind create cluster
docker build -t devops-task:1.0.0 .
kind load docker-image devops-task:1.0.0
kubectl create secret generic devops-task --from-literal=API_KEY="$(openssl rand -hex 16)"
kubectl apply -k k8s/
kubectl rollout status deployment/devops-task
kubectl port-forward svc/devops-task 8081:80
```
The secret is created from the command line, so nothing secret is committed. The app does not use it; it shows the method. The Ingress needs an ingress controller; port-forward is the alternative. The HPA needs metrics-server.

### Rolling update and rollback
```bash
docker build -t devops-task:1.0.1 . && kind load docker-image devops-task:1.0.1
kubectl set image deployment/devops-task app=devops-task:1.0.1
kubectl rollout status deployment/devops-task
kubectl rollout history deployment/devops-task
kubectl rollout undo deployment/devops-task
```
Output: not run yet.

### Changes for production on EKS
AWS Load Balancer Controller for ingress, External Secrets with Secrets Manager, Karpenter or Cluster Autoscaler for nodes, IAM roles for service accounts, images from ECR, at least 2 availability zones.

## AWS deployment (not tested)
```bash
cd terraform
terraform init -backend-config="bucket=YOUR_STATE_BUCKET" -backend-config="region=ap-south-1"
terraform plan -var-file=staging.tfvars
terraform apply -var-file=staging.tfvars
terraform destroy -var-file=staging.tfvars
```
Use a separate workspace or backend key for production so the two do not share state.

GitHub variables needed for deploy: `AWS_ROLE_ARN`, `AWS_REGION`, `EC2_INSTANCE_ID`. No stored AWS keys (OIDC). The GitHub OIDC provider and deploy role are not in this Terraform and must be created first. The GHCR package must be public so EC2 can pull it. The deploy job is skipped while `AWS_ROLE_ARN` is empty.

## Architecture
```mermaid
flowchart LR
  C[Commit / PR] --> CI[Lint, test, scan] --> R[GHCR] --> D[SSM deploy] --> E[EC2 container] --> CW[CloudWatch Logs]
  CI --> K[Image loaded into kind] --> DEP[Deployment, Service, HPA]
  APP[App] -->|/metrics| P[Prometheus]
  N[Node Exporter] --> P
  CA[cAdvisor] --> P
  APP -->|stdout| AL[Alloy] --> L[Loki]
  P --> G[Grafana]
  L --> G
```

## Design decisions
- Alpine over distroless: has a shell and wget for the health check and debugging; slightly larger.
- One EC2 over ECS/EKS: smallest thing that meets the task; no high availability.
- Tags: commit SHA (exact build) and version from package.json. Bump the version for each release.
- GHCR: uses the built-in token, so no registry password.
- SSM over SSH: no port 22 and no SSH keys.

## Deployment and rollback
PR checks, merge to main, build and push, deploy by SHA, health check. If the check fails, `deploy.sh` restarts the previous image. Replacing the single container causes a few seconds of downtime. Manual rollback: run `deploy.sh` with an older SHA.

## Security
Non-root user, read-only filesystem, dropped capabilities (Kubernetes), Trivy fails on CRITICAL findings, IMDSv2 required, log permissions limited to one log group. The SSM managed policy is broader than strictly needed. Port 8080 is open to the internet over plain HTTP; production needs a load balancer with TLS. `/fail` is on only when `DEBUG_ROUTES=true`.

## Rough monthly AWS cost (check the AWS calculator)
| Setup | Estimate |
|---|---|
| This setup: 1 t3.micro, 8 GB disk, public IP, logs | about 15 USD |
| Production: 2 instances, load balancer, logs | about 50 to 70 USD |

## With more time
Test on AWS, create the OIDC role in Terraform, TLS and a load balancer, Alertmanager, Docker socket proxy, pin actions and base image by digest.

## AI use
I used Claude (AI) to write the code, configuration and this README. I ran the app, Docker Compose, the dashboards and the GitHub Actions pipeline. I am still learning parts of this setup.
