package ie.nci.gatewaytestbed.scg;

import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.HttpMethod;
import org.springframework.security.config.Customizer;
import org.springframework.security.config.annotation.web.reactive.EnableWebFluxSecurity;
import org.springframework.security.config.web.server.ServerHttpSecurity;
import org.springframework.security.web.server.SecurityWebFilterChain;
import org.springframework.security.web.server.context.NoOpServerSecurityContextRepository;
import org.springframework.security.web.server.savedrequest.NoOpServerRequestCache;

/**
 * Authentication (OWASP API2) and authorisation (API5, and API1 when owner-check is on).
 *
 * Scopes come from the Cognito access token's "scope" claim; Spring maps each one to an
 * authority "SCOPE_&lt;scope&gt;". Missing or invalid token -> 401; valid token without the
 * required scope -> 403 (RFC 6750 "insufficient_scope").
 */
@Configuration
@EnableWebFluxSecurity
public class SecurityConfig {

    static final String READ = "SCOPE_testbed/items.read";
    static final String WRITE = "SCOPE_testbed/items.write";
    static final String ADMIN = "SCOPE_testbed/admin";

    @Bean
    SecurityWebFilterChain securityWebFilterChain(ServerHttpSecurity http, TestbedProperties props) {
        OwnerAuthorizationManager orders = new OwnerAuthorizationManager(props.security().ownerCheck());

        return http
                // Stateless API: no sessions, no CSRF, no login pages.
                .csrf(ServerHttpSecurity.CsrfSpec::disable)
                .httpBasic(ServerHttpSecurity.HttpBasicSpec::disable)
                .formLogin(ServerHttpSecurity.FormLoginSpec::disable)
                .logout(ServerHttpSecurity.LogoutSpec::disable)
                .requestCache(c -> c.requestCache(NoOpServerRequestCache.getInstance()))
                .securityContextRepository(NoOpServerSecurityContextRepository.getInstance())
                .authorizeExchange(a -> a
                        .pathMatchers(HttpMethod.GET, "/api/ping").permitAll()
                        .pathMatchers(HttpMethod.GET, "/api/items", "/api/items/**", "/api/compute").hasAuthority(READ)
                        .pathMatchers(HttpMethod.POST, "/api/items").hasAuthority(WRITE)
                        .pathMatchers("/api/admin/**").hasAuthority(ADMIN)
                        .pathMatchers(HttpMethod.GET, "/api/users/{userId}/orders/**").access(orders)
                        .anyExchange().authenticated())
                .oauth2ResourceServer(o -> o.jwt(Customizer.withDefaults()))
                .build();
    }
}
