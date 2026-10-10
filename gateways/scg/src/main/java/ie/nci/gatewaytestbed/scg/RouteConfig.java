package ie.nci.gatewaytestbed.scg;

import org.springframework.cloud.gateway.filter.ratelimit.KeyResolver;
import org.springframework.cloud.gateway.filter.ratelimit.RedisRateLimiter;
import org.springframework.cloud.gateway.route.RouteLocator;
import org.springframework.cloud.gateway.route.builder.RouteLocatorBuilder;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.HttpMethod;
import org.springframework.http.MediaType;
import org.springframework.security.oauth2.server.resource.authentication.JwtAuthenticationToken;
import reactor.core.publisher.Mono;

/**
 * Routes, defined in Java so they do not depend on property-prefix changes between
 * Spring Cloud Gateway versions.
 *
 * <pre>
 *   ping                  GET  /api/ping   -> backend   (public, no rate limit)
 *   items-create-strict   POST /api/items  -> backend   (only when strict-body is on: body validated first)
 *   api                        /api/**     -> backend   (rate limited per client_id)
 * </pre>
 * Anything outside /api/** has no route and gets 404 (after authentication).
 * Authentication and authorisation happen earlier, in {@link SecurityConfig}.
 */
@Configuration
public class RouteConfig {

    /** Token bucket in Redis: replenishRate tokens per second, bucket of burstCapacity, 1 token per request. */
    @Bean
    RedisRateLimiter redisRateLimiter(TestbedProperties props) {
        return new RedisRateLimiter(props.rateLimit().replenishRate(), props.rateLimit().burstCapacity(), 1);
    }

    /** One bucket per Cognito app client, the same key Kong uses (limit_by: consumer). */
    @Bean
    KeyResolver clientIdKeyResolver() {
        return exchange -> exchange.getPrincipal()
                .filter(JwtAuthenticationToken.class::isInstance)
                .cast(JwtAuthenticationToken.class)
                .flatMap(token -> Mono.justOrEmpty(token.getToken().getClaimAsString("client_id")));
    }

    @Bean
    RouteLocator routes(RouteLocatorBuilder builder, TestbedProperties props,
                        RedisRateLimiter rateLimiter, KeyResolver keyResolver,
                        CreateItemValidator validator) {
        String backend = props.backendUri();
        RouteLocatorBuilder.Builder routes = builder.routes()
                .route("ping", r -> r.order(-2)
                        .path("/api/ping").and().method(HttpMethod.GET)
                        .uri(backend));

        if (props.security().strictBody()) {
            routes = routes.route("items-create-strict", r -> r.order(-1)
                    .path("/api/items").and().method(HttpMethod.POST)
                    .filters(f -> f
                            .requestRateLimiter(c -> c.setRateLimiter(rateLimiter).setKeyResolver(keyResolver))
                            .modifyRequestBody(String.class, String.class, MediaType.APPLICATION_JSON_VALUE,
                                    (exchange, body) -> validator.check(body)))
                    .uri(backend));
        }

        routes = routes.route("api", r -> r.order(0)
                .path("/api/**")
                .filters(f -> f.requestRateLimiter(c -> c.setRateLimiter(rateLimiter).setKeyResolver(keyResolver)))
                .uri(backend));

        return routes.build();
    }
}
