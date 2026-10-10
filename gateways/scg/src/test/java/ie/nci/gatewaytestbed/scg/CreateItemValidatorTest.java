package ie.nci.gatewaytestbed.scg;

import static org.assertj.core.api.Assertions.assertThat;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.Test;
import org.springframework.web.server.ResponseStatusException;
import reactor.test.StepVerifier;

class CreateItemValidatorTest {

    private final CreateItemValidator validator = new CreateItemValidator(new ObjectMapper());

    @Test
    void acceptsValidBody() {
        assertThat(validator.validate("{\"name\":\"x\",\"price\":1.5}")).isEmpty();
        assertThat(validator.validate("{\"name\":\"x\",\"description\":\"d\",\"price\":0}")).isEmpty();
    }

    @Test
    void rejectsPrivilegedFields() {
        assertThat(validator.validate("{\"name\":\"x\",\"price\":1,\"owner\":\"admin\",\"featured\":true}"))
                .contains("unknown field: owner", "unknown field: featured");
    }

    @Test
    void rejectsMissingOrBadValues() {
        assertThat(validator.validate("{\"price\":1}")).isNotEmpty();
        assertThat(validator.validate("{\"name\":\"\",\"price\":1}")).isNotEmpty();
        assertThat(validator.validate("{\"name\":\"x\",\"price\":-1}")).isNotEmpty();
        assertThat(validator.validate("{\"name\":\"x\",\"price\":\"1\"}")).isNotEmpty();
        assertThat(validator.validate("[1,2]")).isNotEmpty();
        assertThat(validator.validate("not json")).containsExactly("malformed JSON");
        assertThat(validator.validate(null)).isNotEmpty();
    }

    @Test
    void checkFailsWith400() {
        StepVerifier.create(validator.check("{\"name\":\"x\",\"price\":1,\"owner\":\"admin\"}"))
                .expectErrorSatisfies(e -> assertThat(((ResponseStatusException) e).getStatusCode().value()).isEqualTo(400))
                .verify();
        StepVerifier.create(validator.check("{\"name\":\"x\",\"price\":1}"))
                .expectNext("{\"name\":\"x\",\"price\":1}")
                .verifyComplete();
    }
}
