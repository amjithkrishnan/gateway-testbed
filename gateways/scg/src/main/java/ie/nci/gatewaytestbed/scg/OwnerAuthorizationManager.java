package ie.nci.gatewaytestbed.scg;

import org.springframework.security.authorization.AuthorizationDecision;
import org.springframework.security.authorization.ReactiveAuthorizationManager;
import org.springframework.security.core.Authentication;
import org.springframework.security.oauth2.server.resource.authentication.JwtAuthenticationToken;
import org.springframework.security.web.server.authorization.AuthorizationContext;
import reactor.core.publisher.Mono;

/**
 * Access rule for /api/users/{userId}/orders/**.
 *
 * Always: the token must be a Cognito *user* access token (scope aws.cognito.signin.user.admin),
 * so machine tokens (reader/writer/admin) are refused, as on AWS API Gateway and Kong.
 * With owner-check on (OWASP API1): the token's "username" claim must also equal {userId}.
 */
public class OwnerAuthorizationManager implements ReactiveAuthorizationManager<AuthorizationContext> {

    static final String USER_SCOPE = "SCOPE_aws.cognito.signin.user.admin";

    private final boolean ownerCheck;

    public OwnerAuthorizationManager(boolean ownerCheck) {
        this.ownerCheck = ownerCheck;
    }

    @Override
    public Mono<AuthorizationDecision> check(Mono<Authentication> authentication, AuthorizationContext context) {
        Object userId = context.getVariables().get("userId");
        return authentication
                .filter(Authentication::isAuthenticated)
                .filter(JwtAuthenticationToken.class::isInstance)
                .cast(JwtAuthenticationToken.class)
                .map(token -> new AuthorizationDecision(isAllowed(token, userId)))
                .defaultIfEmpty(new AuthorizationDecision(false));
    }

    boolean isAllowed(JwtAuthenticationToken token, Object userId) {
        boolean userToken = token.getAuthorities().stream()
                .anyMatch(a -> USER_SCOPE.equals(a.getAuthority()));
        if (!userToken) {
            return false;
        }
        if (!ownerCheck) {
            return true;
        }
        String username = token.getToken().getClaimAsString("username");
        return username != null && userId != null && username.equals(userId.toString());
    }
}
