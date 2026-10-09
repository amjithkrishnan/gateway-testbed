# ---- Build stage ----
FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /src
COPY pom.xml .
RUN mvn -B -q dependency:go-offline
COPY src ./src
RUN mvn -B -q package -DskipTests

# ---- Runtime stage ----
FROM eclipse-temurin:21-jre
WORKDIR /app
RUN useradd --system --uid 10001 app
COPY --from=build /src/target/backend.jar /app/backend.jar
USER app

# 8080 = API traffic (behind the gateways / NLB), 8081 = actuator (health + Prometheus, never routed by gateways)
EXPOSE 8080 8081

# Fixed heap so every task behaves the same; matches a 1 GB ECS task memory limit.
ENV JAVA_OPTS="-Xms512m -Xmx512m -XX:+UseG1GC -XX:+ExitOnOutOfMemoryError"

# No Docker HEALTHCHECK: the NLB target group checks http://<task>:8081/actuator/health/readiness instead.

ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -jar /app/backend.jar"]
