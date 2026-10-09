package ie.nci.gatewaytestbed.backend.web;

import ie.nci.gatewaytestbed.backend.store.InMemoryStore;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.Map;

@RestController
public class PingController {

    private final InMemoryStore store;

    public PingController(InMemoryStore store) {
        this.store = store;
    }

    /** Minimal endpoint for smoke tests and for measuring pure routing overhead. */
    @GetMapping("/api/ping")
    public Map<String, String> ping() {
        return Map.of("status", "ok");
    }

    /**
     * Restores the seed data between test runs.
     *
     * <p>Lives outside {@code /api} so no gateway route exposes it. Call it directly on
     * the backend (or via the NLB) from the test runner before each run.</p>
     */
    @PostMapping("/internal/reset")
    public ResponseEntity<Map<String, String>> reset() {
        store.reset();
        return ResponseEntity.ok(Map.of("status", "reset"));
    }
}
