package ie.nci.gatewaytestbed.backend.store;

import ie.nci.gatewaytestbed.backend.model.Item;
import ie.nci.gatewaytestbed.backend.model.Order;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Random;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentSkipListMap;
import java.util.concurrent.atomic.AtomicLong;

/**
 * Thread-safe in-memory data store.
 *
 * <p>An in-memory store keeps database latency out of the measurements, so differences
 * between runs come from the gateways rather than from storage. Seed data is generated
 * from a fixed random seed, so every task and every run starts with identical data.</p>
 */
@Component
public class InMemoryStore {

    private final ConcurrentSkipListMap<Long, Item> items = new ConcurrentSkipListMap<>();
    private final Map<String, List<Order>> ordersByUser = new ConcurrentHashMap<>();
    private final AtomicLong itemSeq = new AtomicLong();
    private final AtomicLong orderSeq = new AtomicLong();
    private final int seedItems;
    private final int seedUsers;
    private final int ordersPerUser;

    public InMemoryStore(
            @Value("${testbed.seed.items:1000}") int seedItems,
            @Value("${testbed.seed.users:50}") int seedUsers,
            @Value("${testbed.seed.orders-per-user:5}") int ordersPerUser) {
        this.seedItems = seedItems;
        this.seedUsers = seedUsers;
        this.ordersPerUser = ordersPerUser;
        seed();
    }

    /** Clears all data and reloads the seed, so each test run can start from the same state. */
    public synchronized void reset() {
        items.clear();
        ordersByUser.clear();
        itemSeq.set(0);
        orderSeq.set(0);
        seed();
    }

    private void seed() {
        Random random = new Random(42);
        Instant now = Instant.parse("2026-01-01T00:00:00Z");
        for (int i = 0; i < seedItems; i++) {
            long id = itemSeq.incrementAndGet();
            BigDecimal price = BigDecimal.valueOf(1 + random.nextInt(50_000), 2);
            items.put(id, new Item(id, "Item " + id,
                    "Seed item " + id + " used for load and security testing.",
                    price, "system", false, now));
        }
        for (int u = 1; u <= seedUsers; u++) {
            String userId = "user" + u;
            List<Order> orders = new ArrayList<>();
            for (int o = 0; o < ordersPerUser; o++) {
                long id = orderSeq.incrementAndGet();
                List<Long> itemIds = List.of(
                        1L + random.nextInt(Math.max(seedItems, 1)),
                        1L + random.nextInt(Math.max(seedItems, 1)));
                BigDecimal total = itemIds.stream()
                        .map(items::get)
                        .filter(java.util.Objects::nonNull)
                        .map(Item::price)
                        .reduce(BigDecimal.ZERO, BigDecimal::add)
                        .setScale(2, RoundingMode.HALF_UP);
                orders.add(new Order(id, userId, itemIds, total, now));
            }
            ordersByUser.put(userId, List.copyOf(orders));
        }
    }

    public List<Item> listItems(int page, int size) {
        return items.values().stream()
                .skip((long) page * size)
                .limit(size)
                .toList();
    }

    public long countItems() {
        return items.size();
    }

    public Optional<Item> findItem(long id) {
        return Optional.ofNullable(items.get(id));
    }

    public Item createItem(String name, String description, BigDecimal price, String owner, boolean featured) {
        long id = itemSeq.incrementAndGet();
        Item item = new Item(id, name, description, price.setScale(2, RoundingMode.HALF_UP),
                owner, featured, Instant.now());
        items.put(id, item);
        return item;
    }

    public boolean deleteItem(long id) {
        return items.remove(id) != null;
    }

    public List<Order> ordersFor(String userId) {
        return ordersByUser.getOrDefault(userId, List.of()).stream()
                .sorted(Comparator.comparingLong(Order::id))
                .toList();
    }

    public Optional<Order> findOrder(String userId, long orderId) {
        return ordersByUser.getOrDefault(userId, List.of()).stream()
                .filter(o -> o.id() == orderId)
                .findFirst();
    }

    public int userCount() {
        return ordersByUser.size();
    }

    public long orderCount() {
        return ordersByUser.values().stream().mapToLong(List::size).sum();
    }
}
