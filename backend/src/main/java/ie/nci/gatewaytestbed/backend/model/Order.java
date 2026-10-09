package ie.nci.gatewaytestbed.backend.model;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.List;

/** An order that belongs to one user; used for the OWASP API1 (object-level authorisation) tests. */
public record Order(
        long id,
        String userId,
        List<Long> itemIds,
        BigDecimal total,
        Instant createdAt) {
}
