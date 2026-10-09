package ie.nci.gatewaytestbed.backend.web;

import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.HexFormat;
import java.util.Map;

/**
 * COMPUTE pattern: a fixed, CPU-bound piece of work.
 *
 * <p>Chained SHA-256 hashing gives a deterministic cost per request, so this endpoint
 * shows how each gateway behaves when the backend, not the gateway, dominates latency.</p>
 */
@RestController
@RequestMapping("/api/compute")
@Validated
public class ComputeController {

    @GetMapping
    public Map<String, Object> compute(
            @RequestParam(defaultValue = "2000") @Min(1) @Max(20000) int iterations) {
        long start = System.nanoTime();
        byte[] digest = "gateway-testbed".getBytes(StandardCharsets.UTF_8);
        try {
            MessageDigest sha = MessageDigest.getInstance("SHA-256");
            for (int i = 0; i < iterations; i++) {
                digest = sha.digest(digest);
            }
        } catch (NoSuchAlgorithmException e) {
            throw new IllegalStateException("SHA-256 not available", e);
        }
        double ms = (System.nanoTime() - start) / 1_000_000.0;
        return Map.of(
                "iterations", iterations,
                "hash", HexFormat.of().formatHex(digest),
                "computeMs", Math.round(ms * 1000) / 1000.0);
    }
}
