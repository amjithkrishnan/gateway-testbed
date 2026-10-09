package ie.nci.gatewaytestbed.backend.web;

import ie.nci.gatewaytestbed.backend.model.CreateItemRequest;
import ie.nci.gatewaytestbed.backend.model.Item;
import ie.nci.gatewaytestbed.backend.model.PageResponse;
import ie.nci.gatewaytestbed.backend.store.InMemoryStore;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import org.springframework.http.ResponseEntity;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.net.URI;

/** LIST, READ and CREATE patterns. */
@RestController
@RequestMapping("/api/items")
@Validated
public class ItemController {

    private final InMemoryStore store;

    public ItemController(InMemoryStore store) {
        this.store = store;
    }

    /** LIST pattern. Larger {@code size} values give larger response payloads. */
    @GetMapping
    public PageResponse<Item> list(
            @RequestParam(defaultValue = "0") @Min(0) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(200) int size) {
        return new PageResponse<>(store.listItems(page, size), page, size, store.countItems());
    }

    /** READ pattern. */
    @GetMapping("/{id}")
    public Item get(@PathVariable long id) {
        return store.findItem(id).orElseThrow(() -> new NotFoundException("Item " + id + " not found"));
    }

    /**
     * CREATE pattern.
     *
     * <p>Intentionally naive: privileged fields ({@code owner}, {@code featured}) are
     * bound if the client sends them. This lets the OWASP API3 test show whether the
     * gateway blocks undocumented fields before they reach the backend.</p>
     */
    @PostMapping
    public ResponseEntity<Item> create(@Valid @RequestBody CreateItemRequest req) {
        Item item = store.createItem(
                req.name(),
                req.description() == null ? "" : req.description(),
                req.price(),
                req.owner() == null ? "anonymous" : req.owner(),
                Boolean.TRUE.equals(req.featured()));
        return ResponseEntity.created(URI.create("/api/items/" + item.id())).body(item);
    }
}
