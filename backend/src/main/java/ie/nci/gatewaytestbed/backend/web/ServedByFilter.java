package ie.nci.gatewaytestbed.backend.web;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;
import java.net.InetAddress;
import java.net.UnknownHostException;

/**
 * Adds {@code X-Served-By} (the task's hostname) and {@code X-Backend-Time-Ms}
 * (time spent inside the backend) to every response.
 *
 * <p>Subtracting X-Backend-Time-Ms from the latency k6 measures separates gateway and
 * network time from backend processing time on every request.</p>
 */
@Component
public class ServedByFilter extends OncePerRequestFilter {

    private final String host;

    public ServedByFilter() {
        String h;
        try {
            h = InetAddress.getLocalHost().getHostName();
        } catch (UnknownHostException e) {
            h = "unknown";
        }
        this.host = h;
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response, FilterChain chain)
            throws ServletException, IOException {
        long start = System.nanoTime();
        response.setHeader("X-Served-By", host);
        try {
            chain.doFilter(request, new TimingResponseWrapper(response, start));
        } finally {
            if (!response.isCommitted()) {
                response.setHeader("X-Backend-Time-Ms", elapsed(start));
            }
        }
    }

    static String elapsed(long start) {
        return String.format(java.util.Locale.ROOT, "%.3f", (System.nanoTime() - start) / 1_000_000.0);
    }

    /** Sets the timing header just before the response body is first written. */
    private static final class TimingResponseWrapper extends jakarta.servlet.http.HttpServletResponseWrapper {
        private final long start;
        private boolean stamped;

        TimingResponseWrapper(HttpServletResponse response, long start) {
            super(response);
            this.start = start;
        }

        private void stamp() {
            if (!stamped && !isCommitted()) {
                setHeader("X-Backend-Time-Ms", elapsed(start));
                stamped = true;
            }
        }

        @Override
        public jakarta.servlet.ServletOutputStream getOutputStream() throws IOException {
            stamp();
            return super.getOutputStream();
        }

        @Override
        public java.io.PrintWriter getWriter() throws IOException {
            stamp();
            return super.getWriter();
        }
    }
}
