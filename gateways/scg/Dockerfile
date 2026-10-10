# ---- Build stage ----
FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /src
COPY pom.xml .
RUN mvn -B -q dependency:go-offline
COPY src ./src
RUN mvn -B -q package

# ---- Runtime stage ----
FROM eclipse-temurin:21-jre
WORKDIR /app
RUN useradd --system --uid 10001 app && mkdir -p /tmp/tls && chown app /tmp/tls
COPY --from=build /src/target/scg-gateway.jar /app/scg-gateway.jar
COPY docker-entrypoint.sh /app/docker-entrypoint.sh
# strip Windows line endings in case the file was checked out with CRLF, then make it executable
RUN sed -i 's/\r$//' /app/docker-entrypoint.sh && chmod 755 /app/docker-entrypoint.sh
USER app

# 8443 = HTTPS proxy (with TLS on ECS), 8081 = actuator (health + Prometheus)
EXPOSE 8443 8081

# Fixed heap so every run behaves the same; fits the 2.5 GB container limit on ECS.
ENV JAVA_OPTS="-Xms1024m -Xmx1024m -XX:+UseG1GC -XX:+ExitOnOutOfMemoryError"

ENTRYPOINT ["/app/docker-entrypoint.sh"]
