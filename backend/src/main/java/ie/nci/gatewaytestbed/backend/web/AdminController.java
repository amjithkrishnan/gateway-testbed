package ie.nci.gatewaytestbed.backend.web;

import ie.nci.gatewaytestbed.backend.store.InMemoryStore;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.Map;

/**
 * Administrative functions for the OWASP API5 (Broken Function Level Authorisation) tests.
 *
 * <p>The backend performs no role check. Each gateway must restrict {@code /api/admin/**}
 * to tokens carrying the admin scope.</p>
 */
@RestController
@RequestMapping("/api/admin")
public class AdminController {

    private final InMemoryStore store;

    public AdminController(InMemoryStore store) {
        this.store = store;
    }

    @GetMapping("/stats")
    public Map<String, Object> stats() {
        return Map.of(
                "items", store.countItems(),
                "users", store.userCount(),
                "orders", store.orderCount());
    }

    @DeleteMapping("/items/{id}")
    public ResponseEntity<Void> deleteItem(@PathVariable long id) {
        if (!store.deleteItem(id)) {
            throw new NotFoundException("Item " + id + " not found");
        }
        return ResponseEntity.noContent().build();
    }
}
