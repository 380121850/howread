package org.ebookdroid.droids;

import com.foobnix.android.utils.LOG;
import com.foobnix.ext.CacheZipUtils;
import com.foobnix.ext.CbzCbrExtractor;
import com.foobnix.ext.Fb2Extractor;
import com.foobnix.hypen.HypenUtils;
import com.foobnix.libmobi.LibMobi;
import com.foobnix.model.AppSP;
import com.foobnix.model.AppState;
import com.foobnix.pdf.info.model.BookCSS;

import org.ebookdroid.core.codec.CodecDocument;
import org.ebookdroid.droids.mupdf.codec.MuPdfDocument;
import org.ebookdroid.droids.mupdf.codec.PdfContext;

import java.io.BufferedOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.util.ArrayList;

public class DocContext extends PdfContext {

    public static String EXT_DOC_HTML = ".doc.html";

    File cacheFile;

    @Override
    public File getCacheFileName(String fileNameOriginal) {
        // key covers every setting the converted HTML actually depends on
        // (footer notes / page numbers / reference mode / text replacement);
        // the old key listed only irrelevant layout toggles, so changing
        // reference mode or replacements never reconverted the book
        fileNameOriginal = fileNameOriginal + BookCSS.get().isAutoHypens + hyphenKeyPart()
                + AppState.get().isReferenceMode + AppState.get().isShowPageNumbers
                + AppState.get().isShowFooterNotesInText
                + AppState.get().isEnableTextReplacement + AppState.get().textReplacementHash
                + AppSP.get().isDouble + AppState.get().isAccurateFontSize + BookCSS.get().isCapitalLetter;
        cacheFile = new File(CacheZipUtils.CACHE_BOOK_DIR, fileNameOriginal.hashCode() + EXT_DOC_HTML);
        return cacheFile;
    }

    @Override
    public CodecDocument openDocumentInner(String fileName, String password) {
        boolean isDoc = CbzCbrExtractor.isDoc(fileName);
        LOG.d("isDOC", "isDOC" + isDoc);
        if (!isDoc) {
            return new TxtContext().openDocumentInner(fileName, password);
        }

        if (!cacheFile.isFile()) {
            String outputTemp = cacheFile.getPath() + ".tmp";
            final int res = LibMobi.convertDocToHtml(fileName, outputTemp);
            LOG.d("convertDocToHtml", res);
            if (res == 0) {
                return new RtfContext().openDocumentInner(fileName, password);
            }

            // Write the hyphenated product to .part and publish it with a
            // rename only when non-empty. The old code wrote the final cache
            // name directly: a failed/cancelled conversion left a 0-byte or
            // half file that the text probe + "kept:" latch then adopted
            // permanently.
            final File part = new File(cacheFile.getPath() + ".part");
            boolean ok = false;
            try {
                FileInputStream in = new FileInputStream(outputTemp);
                OutputStream out = new BufferedOutputStream(new FileOutputStream(part));
                try {
                    HypenUtils.applyLanguage(AppSP.get().hypenLang);
                    Fb2Extractor.generateHyphenFileEpub(new InputStreamReader(in), null, out, null, null, 0, new ArrayList<>());
                    out.flush();
                } finally {
                    out.close();
                    in.close();
                }
                ok = part.length() > 0;
                if (ok && !part.renameTo(cacheFile)) {
                    ok = false;
                }
            } catch (Exception e) {
                LOG.e(e);
            } finally {
                if (!ok) {
                    part.delete();
                }
            }
            if (!ok) {
                // hyphenation failed but the raw conversion may still be a
                // valid HTML: open it instead of a missing/empty cache
                File raw = new File(outputTemp);
                if (raw.isFile() && raw.length() > 0) {
                    return openTextDoc(fileName, raw.getPath(), password);
                }
            }
        }

        return openTextDoc(fileName, cacheFile.getPath(), password);
    }


}
