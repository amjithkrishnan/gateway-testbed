package ie.nci.gatewaytestbed.scg;

import org.springframework.boot.context.properties.ConfigurationProperties;

/** Values from the "testbed" block of application.yml (set through environment variables on ECS). */
@ConfigurationProperties("testbed")
public record TestbedProperties(String backendUri, RateLimit rateLimit, Security security) {

    public record RateLimit(int replenishRate, int burstCapacity) {}

    public record Security(boolean ownerCheck, boolean strictBody) {}
}
