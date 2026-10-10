# Spring Cloud Gateway (gateway 3, framework-based model)

Spring Boot 3.5.6, Spring Cloud 2025.0 (Gateway Server WebFlux 4.3), Java 21.

| File | Role |
|---|---|
| `RouteConfig.java` | Routes (`/api/ping` public; `/api/**` to the backend) and the Redis token-bucket rate limiter keyed on `client_id` |
| `SecurityConfig.java` | JWT validation against the Cognito issuer, plus scope rules per path and method |
| `OwnerAuthorizationManager.java` | Orders routes: user tokens only; with `OWNER_CHECK=true`, also `username == {userId}` (API1) |
| `CreateItemValidator.java` | With `STRICT_BODY=true`: rejects unknown or invalid fields on `POST /api/items` (API3) |
| `application.yml` | All settings, driven by environment variables from the ECS task definition |
| `docker-entrypoint.sh` | Writes the TLS cert and key from ECS into files and turns on the `tls` profile |

Build (unit tests run during the build):

    docker build -t gateway-testbed-scg:1.0.0 .
