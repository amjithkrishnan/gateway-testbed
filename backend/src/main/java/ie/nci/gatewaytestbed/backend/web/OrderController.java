package ie.nci.gatewaytestbed.backend.web;

import ie.nci.gatewaytestbed.backend.model.Order;
import ie.nci.gatewaytestbed.backend.store.InMemoryStore;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

/**
 * Owner-scoped resources for the OWASP API1 (Broken Object Level Authorisation) tests.
 *
 * <p>The backend does not check that the caller owns {@code userId}. Whether
 * {@code user1}'s token can read {@code user2}'s orders therefore depends entirely on
 * the gateway (for example, matching the JWT {@code sub} or username claim to the path).</p>
 */
@RestController
@RequestMapping("/api/users/{userId}/orders")
public class OrderController {

    private final InMemoryStore store;

    public OrderController(InMemoryStore store) {
        this.store = store;
    }

    @GetMapping
    public List<Order> list(@PathVariable String userId) {
        return store.ordersFor(userId);
    }

    @GetMapping("/{orderId}")
    public Order get(@PathVariable String userId, @PathVariable long orderId) {
        return store.findOrder(userId, orderId)
                .orElseThrow(() -> new NotFoundException("Order " + orderId + " not found for " + userId));
    }
}
