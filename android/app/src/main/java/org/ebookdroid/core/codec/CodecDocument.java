package org.ebookdroid.core.codec;

import android.graphics.Bitmap;
import android.graphics.RectF;

import org.ebookdroid.BookType;

import java.util.List;
import java.util.Map;

public interface CodecDocument {

    public long getDocumentHandle();

    int getPageCount();

    int getPageCount(int w, int h, int fsize);

    /**
     * Progressive page count for fast-open: lays out only as many chapters as
     * needed to make {@code uptoPage} reachable and returns the cumulative
     * page count so far. Implementations without progressive layout return
     * -1 ("not supported") so callers fall back to the full count instead of
     * mistaking a full count for partial progress.
     */
    default int getPageCountProgressive(int w, int h, int fsize, int uptoPage) {
        return -1;
    }

    CodecPage getPage(int pageNuber);

    /**
     * Returns a page owned solely by the caller: it comes straight from the
     * codec (never served from the shared page cache), so the caller MUST
     * {@link CodecPage#recycle()} it when done and other threads can never
     * observe it being recycled underneath them. getPage() by contrast may
     * return a shared, cache-backed page that must never be recycled.
     */
    default CodecPage getOwnedPage(int pageNuber) {
        return getPage(pageNuber);
    }

    CodecPage getPageInner(int pageNuber);

    CodecPageInfo getUnifiedPageInfo();

    CodecPageInfo getPageInfo(int pageNuber);

    List<? extends RectF> searchText(int pageNuber, final String pattern) throws DocSearchNotSupported;

    List<OutlineLink> getOutline();

    Map<String, String> getFootNotes();

    List<String> getMediaAttachments();

    void recycle();

    BookType getBookType();

    /**
     * @return <code>true</code> if instance has been recycled
     */
    boolean isRecycled();

    Bitmap getEmbeddedThumbnail();

    public static class DocSearchNotSupported extends Exception {

        /**
         * Serial version UID
         */
        private static final long serialVersionUID = 6741243859033574916L;

    }

	boolean hasChanges();
	void deleteAnnotation(long pageNumber, int index);

	void saveAnnotations(String path);

    String documentToHtml();

    String getBookTitle();

    String getBookAuthor();

    String getMeta(String option);

    List<String> getMetaKeys();

    void setMeta(String key, String value);
}
