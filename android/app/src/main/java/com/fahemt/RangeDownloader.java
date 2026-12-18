package com.fahemt;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.RandomAccessFile;
import java.net.HttpURLConnection;
import java.net.URL;

/**
 * محرك تنزيل يدعم الإيقاف والاستكمال من نفس النقطة عبر HTTP Range.
 *
 * لا يستخدم أي API خاص بأندرويد (java.net + java.io فقط) حتى يُختبَر على JVM
 * بنفس الكود الذي يعمل داخل التطبيق: نوقف بعد N بايت، ثم نستكمل فيرسل
 * "Range: bytes=N-" ويكتب من نفس الموضع في نفس الملف.
 */
public final class RangeDownloader {

    /** حالة التنزيل بعد محاولة واحدة. */
    public static final class Result {
        public final long bytes;
        public final long total;
        public final boolean complete;
        public final boolean paused;
        public final int lastStatus;
        public final String rangeHeader;
        public final String contentRange;

        Result(long bytes, long total, boolean complete, boolean paused,
               int lastStatus, String rangeHeader, String contentRange) {
            this.bytes = bytes;
            this.total = total;
            this.complete = complete;
            this.paused = paused;
            this.lastStatus = lastStatus;
            this.rangeHeader = rangeHeader;
            this.contentRange = contentRange;
        }

        public String describe() {
            return "status=" + lastStatus + " range=" + (rangeHeader == null ? "-" : rangeHeader)
                    + " contentRange=" + (contentRange == null ? "-" : contentRange)
                    + " bytes=" + bytes + " total=" + total
                    + " complete=" + complete + " paused=" + paused;
        }
    }

    public interface Listener {
        /** تُستدعى بعد كل جزء مكتوب فعليًا على القرص. */
        void onProgress(long downloaded, long total);

        /** لو أعادت true يتوقف التنزيل ويبقى الملف كما هو للاستكمال. */
        boolean isPaused();
    }

    private static final int BUFFER = 64 * 1024;
    private static final long SYNC_EVERY = 4L * 1024 * 1024;

    private final URL url;
    private final File file;
    private final Listener listener;
    private final long expectedTotal;

    private volatile HttpURLConnection connection;
    private volatile boolean cancelled;

    public RangeDownloader(String url, File file, long expectedTotal, Listener listener) throws IOException {
        this.url = new URL(url);
        this.file = file;
        this.expectedTotal = Math.max(0, expectedTotal);
        this.listener = listener;
    }

    /** يقطع الاتصال فورًا (يُستخدم للإيقاف المؤقت أو الإلغاء). */
    public void abort() {
        cancelled = true;
        HttpURLConnection c = connection;
        if (c != null) {
            try {
                c.disconnect();
            } catch (Throwable ignored) {
            }
        }
    }

    public long existingBytes() {
        return file.exists() ? file.length() : 0L;
    }

    /**
     * ينزّل بقية الملف من حجمه الحالي. يُرجع نتيجة المحاولة (قد تكون paused أو complete)،
     * ويرمي IOException عند انقطاع الشبكة أو خطأ HTTP ليعيد المستدعي المحاولة.
     */
    public Result run() throws IOException {
        long existing = existingBytes();
        if (cancelled) {
            return new Result(existing, totalGuess(existing), false, true, 0, null, null);
        }

        File parent = file.getParentFile();
        if (parent != null && !parent.exists()) parent.mkdirs();

        HttpURLConnection c = (HttpURLConnection) url.openConnection();
        connection = c;
        try {
            c.setConnectTimeout(20000);
            c.setReadTimeout(30000);
            c.setInstanceFollowRedirects(true);
            c.setUseCaches(false);
            // بدون هذا قد يرد السيرفر بجسم مضغوط فلا يطابق حجم البايتات المعلن
            c.setRequestProperty("Accept-Encoding", "identity");
            String range = null;
            if (existing > 0) {
                range = "bytes=" + existing + "-";
                c.setRequestProperty("Range", range);
            }

            int code = c.getResponseCode();
            String contentRange = c.getHeaderField("Content-Range");

            if (code == 416) {
                // الملف مكتمل بالفعل (السيرفر يرفض استكمالًا بعد نهاية الملف)
                long total = totalFromContentRange(contentRange, existing);
                boolean complete = total <= 0 || existing >= total;
                return new Result(existing, total, complete, false, code, range, contentRange);
            }
            if (code != 200 && code != 206) {
                throw new IOException("HTTP " + code);
            }
            if (code == 200 && existing > 0) {
                // السيرفر لا يدعم الاستكمال: نبدأ من الأول بملف فارغ
                existing = 0;
                range = null;
                contentRange = null;
            }

            long total;
            if (code == 206) {
                total = totalFromContentRange(contentRange, 0);
                if (total <= 0) total = existing + Math.max(0, c.getContentLengthLong());
            } else {
                long len = c.getContentLengthLong();
                total = len > 0 ? len : expectedTotal;
            }
            if (total <= 0) total = expectedTotal;

            RandomAccessFile raf = new RandomAccessFile(file, "rw");
            long done = existing;
            long lastSync = existing;
            try {
                raf.seek(existing);
                InputStream in = c.getInputStream();
                byte[] buf = new byte[BUFFER];
                int n;
                while ((n = in.read(buf)) > 0) {
                    if (cancelled || listener.isPaused()) {
                        return new Result(done, total, false, true, code, range, contentRange);
                    }
                    raf.write(buf, 0, n);
                    done += n;
                    if (done - lastSync >= SYNC_EVERY) {
                        raf.getFD().sync();
                        lastSync = done;
                    }
                    listener.onProgress(done, total);
                }
                raf.getFD().sync();
            } finally {
                try {
                    raf.close();
                } catch (Throwable ignored) {
                }
            }

            boolean complete = total <= 0 || done >= total;
            return new Result(done, total, complete, false, code, range, contentRange);
        } finally {
            connection = null;
            try {
                c.disconnect();
            } catch (Throwable ignored) {
            }
        }
    }

    private long totalGuess(long existing) {
        return expectedTotal > 0 ? expectedTotal : existing;
    }

    private static long totalFromContentRange(String contentRange, long fallback) {
        if (contentRange == null) return fallback;
        int slash = contentRange.lastIndexOf('/');
        if (slash < 0) return fallback;
        try {
            return Long.parseLong(contentRange.substring(slash + 1).trim());
        } catch (NumberFormatException e) {
            return fallback;
        }
    }
}
