package ie.nci.gatewaytestbed.scg;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.Set;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Component;
import org.springframework.web.server.ResponseStatusException;
import reactor.core.publisher.Mono;

/**
 * OWASP API3 control (used only when testbed.security.strict-body is on).
 * Same rules as the CreateItem schema in backend/openapi.yaml and the AWS API Gateway model:
 * object; only name, description, price; name 1-100 chars; description up to 1000; price >= 0.
 */
@Component
public class CreateItemValidator {

    private static final Set<String> ALLOWED = Set.of("name", "description", "price");

    private final ObjectMapper mapper;

    public CreateItemValidator(ObjectMapper mapper) {
        this.mapper = mapper;
    }

    /** Passes the body on unchanged, or fails the request with 400. */
    public Mono<String> check(String body) {
        List<String> problems = validate(body);
        if (problems.isEmpty()) {
            return Mono.just(body);
        }
        return Mono.error(new ResponseStatusException(HttpStatus.BAD_REQUEST, String.join("; ", problems)));
    }

    List<String> validate(String body) {
        List<String> problems = new ArrayList<>();
        if (body == null || body.isBlank()) {
            problems.add("request body is required");
            return problems;
        }
        JsonNode root;
        try {
            root = mapper.readTree(body);
        } catch (Exception e) {
            problems.add("malformed JSON");
            return problems;
        }
        if (root == null || !root.isObject()) {
            problems.add("body must be a JSON object");
            return problems;
        }

        for (Iterator<String> it = root.fieldNames(); it.hasNext(); ) {
            String field = it.next();
            if (!ALLOWED.contains(field)) {
                problems.add("unknown field: " + field);
            }
        }

        JsonNode name = root.get("name");
        if (name == null || !name.isTextual()) {
            problems.add("name is required and must be a string");
        } else if (name.asText().isEmpty() || name.asText().length() > 100) {
            problems.add("name must be 1-100 characters");
        }

        JsonNode description = root.get("description");
        if (description != null && !description.isNull()) {
            if (!description.isTextual()) {
                problems.add("description must be a string");
            } else if (description.asText().length() > 1000) {
                problems.add("description must be at most 1000 characters");
            }
        }

        JsonNode price = root.get("price");
        if (price == null || !price.isNumber()) {
            problems.add("price is required and must be a number");
        } else if (price.decimalValue().signum() < 0) {
            problems.add("price must be >= 0");
        }
        return problems;
    }
}
