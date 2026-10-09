package ie.nci.gatewaytestbed.backend;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;

/**
 * Shared backend for the API gateway test-bed.
 *
 * <p>The same service sits behind AWS API Gateway, Spring Cloud Gateway and Kong,
 * and is also called directly as the no-gateway baseline. It deliberately enforces
 * no authentication, authorisation or rate limiting itself, so that every security
 * result reflects what the gateway in front of it does.</p>
 */
@SpringBootApplication
public class BackendApplication {

    public static void main(String[] args) {
        SpringApplication.run(BackendApplication.class, args);
    }
}
