#!/bin/sh
# Writes the TLS certificate and key (injected by ECS as environment variables) to files that
# only this user can read, turns on the "tls" Spring profile, then starts the gateway.
set -e
if [ -n "$TLS_CERT_PEM" ] && [ -n "$TLS_KEY_PEM" ]; then
  umask 077
  printf '%s\n' "$TLS_CERT_PEM" > /tmp/tls/cert.pem
  printf '%s\n' "$TLS_KEY_PEM"  > /tmp/tls/key.pem
  unset TLS_KEY_PEM
  export SPRING_PROFILES_ACTIVE="${SPRING_PROFILES_ACTIVE:+$SPRING_PROFILES_ACTIVE,}tls"
fi
exec java $JAVA_OPTS -jar /app/scg-gateway.jar
