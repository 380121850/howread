package org.ebookdroid.core.codec;

import android.graphics.Bitmap;
import android.graphics.PointF;
import android.graphics.RectF;

import com.foobnix.pdf.info.model.AnnotationType;

import org.ebookdroid.common.bitmaps.BitmapRef;
import org.ebookdroid.droids.mupdf.codec.TextWord;

import java.util.List;

public interface CodecPage {

	int getWidth();

	int getHeight();

	BitmapRef renderBitmap(int width, int height, RectF pageSliceBounds, boolean cache);

    BitmapRef renderBitmapSimple(int width, int height, RectF pageSliceBounds);


	Bitmap renderThumbnail(int width);

	Bitmap renderThumbnail(int width, int originW, int originH);

	List<PageLink> getPageLinks();

	List<Annotation> getAnnotations();
	List<Annotation> getAnnotationsImpl();

	public TextWord[][] getText();

	void recycle();

	boolean isRecycled();

    public void addAnnotation(float[] color, PointF[][] points, float width, float alpha);

	long getPageHandle();

	void addMarkupAnnotation(PointF[] quadPoints, AnnotationType type, float[] color);

	void addTextNote(PointF[] quadPoints, String text, float[] color);

	/* P1-A: shape-family creation; default no-op so non-PDF codecs (DjVu etc.)
	 * keep compiling untouched */
	default void addShapeAnnotation(int kind, PointF a, PointF b, float[] color, float width, boolean arrowEnd) {
	}

	default void addPathAnnotation(boolean polygon, PointF[] points, float[] color, float width) {
	}

	default void addCaretAnnotation(PointF a, PointF b, float[] color) {
	}

	default void addStampAnnotation(PointF p, String name, float[] color) {
	}

    String getPageHTML();

    String getPageHTMLWithImages();

    int getCharCount();

}
