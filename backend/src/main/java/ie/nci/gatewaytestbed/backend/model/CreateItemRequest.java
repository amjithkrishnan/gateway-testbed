package ie.nci.gatewaytestbed.backend.model;

import jakarta.validation.constraints.DecimalMin;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;

import java.math.BigDecimal;

/**
 * Body of {@code POST /api/items}.
 *
 * <p>The documented, client-settable fields are {@code name}, {@code description} and
 * {@code price}. {@code owner} and {@code featured} are accepted too, which is the
 * intentional mass-assignment weakness the gateway is expected to block.</p>
 */
public record CreateItemRequest(
        @NotBlank @Size(max = 100) String name,
        @Size(max = 1000) String description,
        @NotNull @DecimalMin("0.00") BigDecimal price,
        String owner,
        Boolean featured) {
}
