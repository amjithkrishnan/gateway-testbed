package ie.nci.gatewaytestbed.backend;

import ie.nci.gatewaytestbed.backend.store.InMemoryStore;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;

import static org.hamcrest.Matchers.matchesPattern;
import static org.hamcrest.Matchers.hasSize;
import static org.hamcrest.Matchers.notNullValue;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.delete;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@SpringBootTest(properties = "management.server.port=-1")
@AutoConfigureMockMvc
class BackendApiTest {

    @Autowired
    MockMvc mvc;

    @Autowired
    InMemoryStore store;

    @BeforeEach
    void reset() {
        store.reset();
    }

    @Test
    void pingReturnsOkWithTracingHeaders() throws Exception {
        mvc.perform(get("/api/ping"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("ok"))
                .andExpect(header().string("X-Served-By", notNullValue()))
                .andExpect(header().string("X-Backend-Time-Ms", notNullValue()));
    }

    @Test
    void listReturnsRequestedPageSize() throws Exception {
        mvc.perform(get("/api/items").param("page", "1").param("size", "50"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.items", hasSize(50)))
                .andExpect(jsonPath("$.items[0].id").value(51))
                .andExpect(jsonPath("$.total").value(1000));
    }

    @Test
    void listRejectsOversizedPage() throws Exception {
        mvc.perform(get("/api/items").param("size", "5000"))
                .andExpect(status().isBadRequest());
    }

    @Test
    void readFoundAndNotFound() throws Exception {
        mvc.perform(get("/api/items/7")).andExpect(status().isOk()).andExpect(jsonPath("$.id").value(7));
        mvc.perform(get("/api/items/999999")).andExpect(status().isNotFound())
                .andExpect(jsonPath("$.error").value("Item 999999 not found"));
    }

    @Test
    void createReturns201AndLocation() throws Exception {
        mvc.perform(post("/api/items").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"Test\",\"description\":\"d\",\"price\":9.99}"))
                .andExpect(status().isCreated())
                .andExpect(header().string("Location", "/api/items/1001"))
                .andExpect(jsonPath("$.owner").value("anonymous"))
                .andExpect(jsonPath("$.featured").value(false));
    }

    @Test
    void createBindsPrivilegedFieldsOnPurpose() throws Exception {
        // Intentional weakness: the gateway, not the backend, must block this (OWASP API3).
        mvc.perform(post("/api/items").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"X\",\"price\":1,\"owner\":\"admin\",\"featured\":true}"))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.owner").value("admin"))
                .andExpect(jsonPath("$.featured").value(true));
    }

    @Test
    void createRejectsInvalidBody() throws Exception {
        mvc.perform(post("/api/items").contentType(MediaType.APPLICATION_JSON).content("{\"price\":-1}"))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.error").value("Invalid request"));
    }

    @Test
    void computeIsDeterministic() throws Exception {
        mvc.perform(get("/api/compute").param("iterations", "100"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.iterations").value(100))
                .andExpect(jsonPath("$.hash", matchesPattern("[0-9a-f]{64}")));
    }

    @Test
    void ordersAreScopedByUserInPathOnly() throws Exception {
        mvc.perform(get("/api/users/user1/orders")).andExpect(status().isOk()).andExpect(jsonPath("$", hasSize(5)));
        // No ownership check in the backend: any caller can read user2's orders (OWASP API1 is the gateway's job).
        mvc.perform(get("/api/users/user2/orders/6")).andExpect(status().isOk())
                .andExpect(jsonPath("$.userId").value("user2"));
    }

    @Test
    void adminEndpointsWork() throws Exception {
        mvc.perform(get("/api/admin/stats")).andExpect(status().isOk())
                .andExpect(jsonPath("$.items").value(1000))
                .andExpect(jsonPath("$.orders").value(250));
        mvc.perform(delete("/api/admin/items/1")).andExpect(status().isNoContent());
        mvc.perform(get("/api/items/1")).andExpect(status().isNotFound());
    }

    @Test
    void unknownRouteGivesShortJson404() throws Exception {
        mvc.perform(get("/api/v0/legacy")).andExpect(status().isNotFound())
                .andExpect(jsonPath("$.error").value("Not found"));
    }

    @Test
    void resetRestoresSeed() throws Exception {
        mvc.perform(delete("/api/admin/items/2")).andExpect(status().isNoContent());
        mvc.perform(post("/internal/reset")).andExpect(status().isOk());
        mvc.perform(get("/api/items/2")).andExpect(status().isOk());
    }
}
