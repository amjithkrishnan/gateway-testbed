package ie.nci.gatewaytestbed.scg;

import static org.assertj.core.api.Assertions.assertThat;

import java.time.Instant;
import java.util.List;
import org.junit.jupiter.api.Test;
import org.springframework.security.core.authority.SimpleGrantedAuthority;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.security.oauth2.server.resource.authentication.JwtAuthenticationToken;

class OwnerAuthorizationManagerTest {

    private static JwtAuthenticationToken token(String username, String... authorities) {
        Jwt.Builder jwt = Jwt.withTokenValue("t").header("alg", "RS256")
                .issuedAt(Instant.now()).expiresAt(Instant.now().plusSeconds(60))
                .claim("client_id", "c");
        if (username != null) {
            jwt.claim("username", username);
        }
        return new JwtAuthenticationToken(jwt.build(),
                List.of(authorities).stream().map(SimpleGrantedAuthority::new).toList());
    }

    private final OwnerAuthorizationManager defaultMode = new OwnerAuthorizationManager(false);
    private final OwnerAuthorizationManager hardened = new OwnerAuthorizationManager(true);

    @Test
    void machineTokensAreRefusedInBothModes() {
        JwtAuthenticationToken reader = token(null, "SCOPE_testbed/items.read");
        assertThat(defaultMode.isAllowed(reader, "user1")).isFalse();
        assertThat(hardened.isAllowed(reader, "user1")).isFalse();
    }

    @Test
    void defaultModeLetsAnyUserReadAnyOrders() {
        JwtAuthenticationToken user1 = token("user1", OwnerAuthorizationManager.USER_SCOPE);
        assertThat(defaultMode.isAllowed(user1, "user1")).isTrue();
        assertThat(defaultMode.isAllowed(user1, "user2")).isTrue();
    }

    @Test
    void hardenedModeEnforcesOwnership() {
        JwtAuthenticationToken user1 = token("user1", OwnerAuthorizationManager.USER_SCOPE);
        assertThat(hardened.isAllowed(user1, "user1")).isTrue();
        assertThat(hardened.isAllowed(user1, "user2")).isFalse();
    }
}
