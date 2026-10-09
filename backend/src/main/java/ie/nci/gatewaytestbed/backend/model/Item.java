package ie.nci.gatewaytestbed.backend.model;

import java.math.BigDecimal;
import java.time.Instant;

/**
 * A catalogue item.
 *
 * <p>{@code owner} and {@code featured} are privileged properties: in a well-protected
 * API, a normal client should not be able to set them. The backend binds them
 * naively on purpose (see {@code ItemController#create}), so that the OWASP API3
 * "mass assignment" test measures whether the gateway's request validation stops them.</p>
 */
public record Item(
        long id,
        String name,
        String description,
        BigDecimal price,
        String owner,
        boolean featured,
        Instant createdAt) {
}
