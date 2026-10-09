# Backend service

The single backend that sits behind AWS API Gateway, Spring Cloud Gateway and Kong,
and that the no-gateway baseline calls directly.

It **deliberately enforces no authentication, authorisation or rate limiting**. Every
security result in the study must come from the gateway in front of it, so the backend
stays neutral.

## Endpoints

| Pattern / purpose | Method and path | Scope the gateways should require |
|---|---|---|
| Smoke test | `GET /api/ping` | `items.read` |
| LIST | `GET /api/items?page=0&size=20` (size 1–200) | `items.read` |
| READ | `GET /api/items/{id}` | `items.read` |
| CREATE | `POST /api/items` `{"name","description","price"}` | `items.write` |
| COMPUTE | `GET /api/compute?iterations=2000` (1–20000) | `items.read` |
| OWASP API1 target | `GET /api/users/{userId}/orders[/{orderId}]` | owner only (`userId` = token user) |
| OWASP API5 target | `GET /api/admin/stats`, `DELETE /api/admin/items/{id}` | `admin` |
| Reset seed data | `POST /internal/reset` | never routed by any gateway |
| Health / metrics | `:8081/actuator/health`, `:8081/actuator/prometheus` | management port only |

**Deliberate weaknesses, documented on purpose:**

- `POST /api/items` binds the privileged fields `owner` and `featured` if a client sends them. This is the OWASP API3 mass-assignment target. `openapi.yaml` marks the body `additionalProperties: false`, so a gateway that validates requests against the schema blocks it.
- The order endpoints do not check ownership. This is the OWASP API1 target.
- The admin endpoints do not check roles. This is the OWASP API5 target.

**Response headers:** `X-Served-By` gives the task hostname, and `X-Backend-Time-Ms` gives the time spent inside the backend. Subtracting the backend time from the latency k6 measures separates gateway and network time from backend time.

**Seed data:** 1,000 items and 50 users (`user1`–`user50`) with 5 orders each. It is generated from a fixed random seed, so every run starts with identical data. Call `/internal/reset` before each run.

## Build and run locally

Requires Java 21 and Maven 3.9+.

```bash
mvn test                    # unit tests (MockMvc)
mvn package -DskipTests     # builds target/backend.jar
java -jar target/backend.jar
./scripts/smoke-backend.sh  # in a second terminal; expect "failed: 0"
# Windows PowerShell:
#   powershell -ExecutionPolicy Bypass -File .\scripts\smoke-backend.ps1
```

## Docker

```bash
docker build -t gateway-testbed-backend:1.0.0 .
docker run --rm -p 8080:8080 -p 8081:8081 gateway-testbed-backend:1.0.0
./scripts/smoke-backend.sh
```

## Push to Amazon ECR

```bash
AWS_REGION=eu-west-1
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
REPO=$ACCOUNT.dkr.ecr.$AWS_REGION.amazonaws.com/gateway-testbed-backend

aws ecr create-repository --repository-name gateway-testbed-backend --region $AWS_REGION
aws ecr get-login-password --region $AWS_REGION | docker login --username AWS --password-stdin $ACCOUNT.dkr.ecr.$AWS_REGION.amazonaws.com
docker build --platform linux/amd64 -t $REPO:1.0.0 .
docker push $REPO:1.0.0
```

Always use a fixed tag such as `1.0.0`, not `latest`, so every campaign runs exactly the same image.
