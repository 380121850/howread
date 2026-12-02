package com.foobnix.remote;

import com.foobnix.LibreraApp;
import com.foobnix.android.utils.LOG;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.RandomAccessFile;
import java.security.SecureRandom;
import java.security.cert.X509Certificate;
import java.util.concurrent.TimeUnit;

import javax.net.ssl.SSLContext;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;

import com.burgstaller.okhttp.AuthenticationCacheInterceptor;
import com.burgstaller.okhttp.CachingAuthenticatorDecorator;
import com.burgstaller.okhttp.DispatchingAuthenticator;
import com.burgstaller.okhttp.basic.BasicAuthenticator;
import com.burgstaller.okhttp.digest.CachingAuthenticator;
import com.burgstaller.okhttp.digest.Credentials;
import com.burgstaller.okhttp.digest.DigestAuthenticator;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;

import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * WebDAV random-access data source built on plain HTTP Range requests
 * (OkHttp). Kept deliberately separate from the sardine browsing client:
 * range reads need precise control over status codes and Content-Range
 * validation.
 */
public class WebDavRangeDataSource implements RemoteDataSource {

    /** Shared clients keyed by credential set (connection pool reuse). */
    private static final Map<String, OkHttpClient> CLIENTS = new ConcurrentHashMap<String, OkHttpClient>();

    private final String url;
    private final String fallbackUrl;
    private String activeUrl;
    private final String login;
    private final String password;
    private final boolean trustAll;

    private OkHttpClient client;
    /** Range GETs currently in flight, cancelled by {@link #abort()}. */
    private final java.util.Set<okhttp3.Call> inflight =
            java.util.Collections.newSetFromMap(
                    new java.util.concurrent.ConcurrentHashMap<okhttp3.Call, Boolean>());
    private long size = -1;
    private String etag = "";
    private String lastModified = "";
    /** Set by the open() probe: 206 = real range support, 200 = ignored. */
    private boolean rangeSupported = true;
    /** No-Range server fallback: one full body spooled to this temp file,
     *  then all reads served locally (prevents the O(n^2) prefix re-download
     *  the old "skip offset" path caused). */
    private final Object fullLock = new Object();
    private volatile RandomAccessFile fullRaf;
    private File fullFile;

    public WebDavRangeDataSource(String url, String login, String password, boolean trustAll) {
        this(url, null, login, password, trustAll);
    }

    /**
     * @param fallbackUrl optional second URL tried when the primary 404s
     *                    (legacy shelf rows stored paths relative to the
     *                    start folder instead of the server root)
     */
    public WebDavRangeDataSource(String url, String fallbackUrl, String login, String password,
                                 boolean trustAll) {
        this.url = url;
        this.fallbackUrl = fallbackUrl;
        this.login = login;
        this.password = password;
        this.trustAll = trustAll;
        this.activeUrl = url;
    }

    private static OkHttpClient client(String login, String password, boolean trustAll) {
        final String key = login + "|" + password + "|" + trustAll;
        OkHttpClient cached = CLIENTS.get(key);
        if (cached != null) {
            return cached;
        }
        OkHttpClient.Builder builder = new OkHttpClient.Builder()
                .connectTimeout(15, TimeUnit.SECONDS)
                .writeTimeout(30, TimeUnit.SECONDS)
                .readTimeout(30, TimeUnit.SECONDS)
                // overall per-request budget: a slow-trickling server keeps
                // resetting readTimeout, only callTimeout bounds the request
                .callTimeout(60, TimeUnit.SECONDS);
        if (trustAll) {
            applyTrustAll(builder);
        }
        if (login != null && !login.isEmpty()) {
            Credentials credentials = new Credentials(login, password);
            DispatchingAuthenticator authenticator = new DispatchingAuthenticator.Builder()
                    .with("digest", new DigestAuthenticator(credentials))
                    .with("basic", new BasicAuthenticator(credentials))
                    .build();
            Map<String, CachingAuthenticator> authCache = new ConcurrentHashMap<String, CachingAuthenticator>();
            builder.authenticator(new CachingAuthenticatorDecorator(authenticator, authCache));
            builder.addInterceptor(new AuthenticationCacheInterceptor(authCache));
            // Preemptive Basic: a lenient NAS may answer an anonymous request
            // with a SUCCESS-but-permission-filtered (empty) listing instead
            // of a 401 challenge, so challenge-driven auth never transmits
            // the stored credentials. Servers that reject Basic still fall
            // back to the normal challenge flow above.
            final String preemptive = okhttp3.Credentials.basic(login, password,
                    java.nio.charset.StandardCharsets.UTF_8);
            builder.addInterceptor(chain -> {
                okhttp3.Request req = chain.request();
                if (req.header("Authorization") == null) {
                    req = req.newBuilder().header("Authorization", preemptive).build();
                }
                return chain.proceed(req);
            });
        }
        OkHttpClient created = builder.build();
        CLIENTS.put(key, created);
        return created;
    }

    @SuppressWarnings("deprecation")
    private static void applyTrustAll(OkHttpClient.Builder builder) {
        try {
            final TrustManager[] trustAllCerts = new TrustManager[]{new X509TrustManager() {
                @Override
                public void checkClientTrusted(X509Certificate[] chain, String authType) {
                }

                @Override
                public void checkServerTrusted(X509Certificate[] chain, String authType) {
                }

                @Override
                public X509Certificate[] getAcceptedIssuers() {
                    return new X509Certificate[0];
                }
            }};
            SSLContext sslContext = SSLContext.getInstance("TLS");
            sslContext.init(null, trustAllCerts, new SecureRandom());
            builder.sslSocketFactory(sslContext.getSocketFactory(), (X509TrustManager) trustAllCerts[0]);
            builder.hostnameVerifier((hostname, session) -> true);
        } catch (Exception e) {
            LOG.e(e);
        }
    }

    @Override
    public void open() throws IOException {
        client = client(login, password, trustAll);
        // Size first via a 1-byte range request: HEAD is often disabled and
        // the Content-Range total doubles as proof of range support.
        Response resp = null;
        try {
            resp = probe(url);
            if (resp.code() == 404 && fallbackUrl != null) {
                Response fb = null;
                try {
                    fb = probe(fallbackUrl);
                    if (fb.code() == 206 || fb.code() == 200) {
                        LOG.remote("webdav 404 on " + url
                                + ", retry under startDir ok: " + fallbackUrl);
                        resp.close();
                        resp = fb;
                        fb = null;
                        activeUrl = fallbackUrl;
                    }
                } finally {
                    if (fb != null) {
                        fb.close();
                    }
                }
            }
            if (resp.code() == 206) {
                String cr = resp.header("Content-Range");
                size = parseTotal(cr);
                rangeSupported = true;
                if (size <= 0) {
                    throw new IOException("WebDAV: bad Content-Range: " + cr);
                }
            } else if (resp.code() == 200) {
                // Server ignored Range — full body. Range reads are NOT
                // possible; the opener must degrade to a full fetch
                // (tech-spec §6.5: never fake streaming by skipping).
                size = resp.body().contentLength();
                rangeSupported = false;
                if (size <= 0) {
                    throw new IOException("WebDAV: no size, code " + resp.code());
                }
                LOG.remote("webdav: server ignores Range, degrading to full fetch: " + url);
            } else {
                throw new IOException("WebDAV open failed: HTTP " + resp.code() + " " + url);
            }
            etag = resp.header("ETag", "");
            lastModified = resp.header("Last-Modified", "");
        } finally {
            if (resp != null) {
                resp.close();
            }
        }
    }

    /** Executes the 1-byte Range probe against {@code u} (caller closes). */
    private Response probe(String u) throws IOException {
        Request req = new Request.Builder().url(u).header("Range", "bytes=0-0").build();
        final okhttp3.Call call = client.newCall(req);
        inflight.add(call);
        try {
            return call.execute();
        } finally {
            inflight.remove(call);
        }
    }

    @Override
    public void abort() {
        // fail every in-flight Range read at once: the viewer close path and
        // the download-cancel button call this so a stuck WebDAV read stops
        // holding the global native lock for its whole (formerly unbounded)
        // duration
        for (okhttp3.Call c : inflight) {
            try {
                c.cancel();
            } catch (Exception ignore) {
            }
        }
        inflight.clear();
    }

    private static long parseTotal(String contentRange) {
        // "bytes 0-0/12345"
        if (contentRange == null) {
            return -1;
        }
        int i = contentRange.lastIndexOf('/');
        if (i < 0) {
            return -1;
        }
        try {
            String total = contentRange.substring(i + 1).trim();
            if ("*".equals(total)) {
                return -1;
            }
            return Long.parseLong(total);
        } catch (Exception e) {
            return -1;
        }
    }

    @Override
    public long size() {
        return size;
    }

    @Override
    public int readAt(long offset, byte[] buffer, int off, int len) throws IOException {
        if (offset >= size) {
            return 0;
        }
        if (fullRaf != null) {
            synchronized (fullLock) {
                return readFullLocked(offset, buffer, off, len);
            }
        }
        long end = Math.min(offset + len, size) - 1;
        Request.Builder rb = new Request.Builder().url(activeUrl);
        if (offset > 0 || end < size - 1) {
            rb.header("Range", "bytes=" + offset + "-" + end);
        }
        final long readT0 = android.os.SystemClock.elapsedRealtime();
        Response resp = null;
        final okhttp3.Call call = client.newCall(rb.build());
        inflight.add(call);
        try {
            resp = call.execute();
            if (resp.code() == 416) {
                return 0; // range past EOF
            }
            if (resp.code() != 206 && resp.code() != 200) {
                throw new IOException("WebDAV read failed: HTTP " + resp.code());
            }
            if (resp.code() == 200 && offset > 0) {
                // Server ignored Range and this is not the very first block:
                // spool the single full body once, then serve from disk.
                return spoolFullAndRead(resp, offset, buffer, off, len);
            }
            InputStream in = resp.body().byteStream();
            long skip = resp.code() == 200 ? offset : 0; // 200 = full body
            // skip() may return 0 without advancing: a silent break here used
            // to fill block N with bytes from offset 0 (garbage pages).
            // Discard-read instead, and fail hard when the position cannot
            // be reached — wrong-position data must never be served.
            while (skip > 0) {
                long s = in.skip(skip);
                if (s <= 0) {
                    s = in.read(new byte[8192], 0, (int) Math.min(skip, 8192));
                    if (s <= 0) {
                        throw new IOException(
                                "WebDAV body shorter than expected: cannot reach offset " + offset);
                    }
                }
                skip -= s;
            }
            int total = 0;
            while (total < len) {
                int n = in.read(buffer, off + total, len - total);
                if (n < 0) {
                    break;
                }
                total += n;
            }
            final long expected = Math.min(offset + (long) len, size) - offset;
            if (total < expected) {
                // a short body is a broken transfer, never valid data: serving
                // it used to poison the block cache with a truncated block that
                // then never healed ("cached tens of MB but never opens")
                throw new IOException("WebDAV body truncated at offset " + offset
                        + ": got " + total + " of " + expected);
            }
            final long readMs = android.os.SystemClock.elapsedRealtime() - readT0;
            if (readMs > 3000) {
                LOG.remote("slow range read off=" + offset
                        + " len=" + len + " " + readMs + "ms");
            }
            return total;
        } finally {
            inflight.remove(call);
            if (resp != null) {
                resp.close();
            }
        }
    }

    /** Consumes the current 200 body into a temp file (once) and returns the
     *  requested slice; later readAt calls take the local-file path. */
    private int spoolFullAndRead(Response resp, long offset, byte[] buffer, int off, int len)
            throws IOException {
        synchronized (fullLock) {
            if (fullRaf == null) {
                if (LibreraApp.context == null) {
                    throw new IOException("full-fetch fallback unavailable: no context");
                }
                File f = new File(LibreraApp.context.getCacheDir(),
                        "webdav-full-" + Integer.toHexString(System.identityHashCode(this)) + ".bin");
                FileOutputStream out = null;
                RandomAccessFile raf = null;
                try {
                    out = new FileOutputStream(f);
                    InputStream in = resp.body().byteStream();
                    byte[] tmp = new byte[64 * 1024];
                    long written = 0;
                    int n;
                    while ((n = in.read(tmp)) > 0) {
                        out.write(tmp, 0, n);
                        written += n;
                    }
                    out.flush();
                    out.close();
                    out = null;
                    if (size > 0 && written != size) {
                        throw new IOException("full fetch truncated: " + written
                                + " of " + size);
                    }
                    if (size <= 0) {
                        size = written;
                    }
                    raf = new RandomAccessFile(f, "r");
                    fullFile = f;
                    fullRaf = raf;
                    rangeSupported = false;
                    LOG.remote("webdav: no Range support, full body spooled once: "
                            + written + "B");
                } catch (IOException e) {
                    if (out != null) {
                        try {
                            out.close();
                        } catch (IOException ignore) {
                        }
                    }
                    if (raf != null) {
                        try {
                            raf.close();
                        } catch (IOException ignore) {
                        }
                    }
                    f.delete();
                    throw e;
                }
            } else {
                // another thread finished spooling first: this response is
                // redundant (the caller still closes it)
                try {
                    resp.close();
                } catch (Exception ignore) {
                }
            }
            return readFullLocked(offset, buffer, off, len);
        }
    }

    private int readFullLocked(long offset, byte[] buffer, int off, int len) throws IOException {
        final RandomAccessFile raf = fullRaf;
        if (raf == null) {
            throw new IOException("full-fetch fallback not ready");
        }
        if (offset >= size) {
            return 0;
        }
        final int want = (int) Math.min((long) len, size - offset);
        raf.seek(offset);
        int total = 0;
        while (total < want) {
            int n = raf.read(buffer, off + total, want - total);
            if (n < 0) {
                break;
            }
            total += n;
        }
        if (total < want) {
            throw new IOException("full-fetch read truncated at offset " + offset);
        }
        return total;
    }

    @Override
    public String versionTag() {
        if (!etag.isEmpty()) {
            return etag;
        }
        return size + "-" + lastModified;
    }

    @Override
    public String name() {
        return "webdav";
    }

    @Override
    public boolean supportsRange() {
        return rangeSupported;
    }

    @Override
    public void close() {
        // The shared OkHttpClient / connection pool stays alive for reuse.
        synchronized (fullLock) {
            if (fullRaf != null) {
                try {
                    fullRaf.close();
                } catch (IOException ignore) {
                }
                fullRaf = null;
            }
            if (fullFile != null) {
                fullFile.delete();
                fullFile = null;
            }
        }
    }
}
