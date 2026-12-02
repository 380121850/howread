package org.ebookdroid.droids;

import com.foobnix.android.utils.LOG;
import com.foobnix.ext.CacheZipUtils;
import com.foobnix.ext.Fb2Extractor;
import com.foobnix.hypen.HypenUtils;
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

import at.stefl.opendocument.java.odf.LocatedOpenDocumentFile;
import at.stefl.opendocument.java.odf.OpenDocument;
import at.stefl.opendocument.java.translator.document.DocumentTranslatorUtil;
import at.stefl.opendocument.java.translator.document.TextTranslator;
import at.stefl.opendocument.java.translator.settings.ImageStoreMode;
import at.stefl.opendocument.java.translator.settings.TranslationSettings;
import at.stefl.opendocument.java.util.DefaultFileCache;

public class OdtContext extends PdfContext {


    File cacheFile;
    String fileNameCache;

    @Override
    public File getCacheFileName(String fileNameOriginal) {
        // key covers every setting the converted HTML actually depends on;
        // the old key listed only irrelevant layout toggles
        fileNameCache = fileNameOriginal + BookCSS.get().isAutoHypens + hyphenKeyPart()
                + AppState.get().isReferenceMode + AppState.get().isShowPageNumbers
                + AppState.get().isShowFooterNotesInText
                + AppState.get().isEnableTextReplacement + AppState.get().textReplacementHash
                + AppSP.get().isDouble + AppState.get().isAccurateFontSize + BookCSS.get().isCapitalLetter;
        cacheFile = new File(CacheZipUtils.CACHE_BOOK_DIR, fileNameCache.hashCode() + "-0.html");
        return cacheFile;
    }

    @Override
    public CodecDocument openDocumentInner(String fileName, String password) {

        try {
            if (cacheFile.isFile()) {
                LOG.d("OdtContext cache", cacheFile.getPath());
                return openTextDoc(fileName, cacheFile.getPath(), password);
            }

            // Do NOT wipe CACHE_BOOK_DIR: every other book's conversion cache
            // and footnote json used to be deleted on the first open of a new
            // ODT. Only this book's own temp products are stale.
            final String tempBase = fileNameCache.hashCode() + ".tmp";
            final File[] oldTemps = CacheZipUtils.CACHE_BOOK_DIR.listFiles();
            if (oldTemps != null) {
                for (File f : oldTemps) {
                    if (f.getName().startsWith(tempBase)) {
                        if (f.isDirectory()) {
                            CacheZipUtils.removeFiles(new File[]{f});
                        } else {
                            f.delete();
                        }
                    }
                }
            }

            LocatedOpenDocumentFile documentFile = new LocatedOpenDocumentFile(fileName);

            OpenDocument openDocument = documentFile.getAsDocument();

            TextTranslator translator = new TextTranslator();

            TranslationSettings settings = new TranslationSettings();

            String root = CacheZipUtils.CACHE_BOOK_DIR.getPath();
            settings.setCache(new DefaultFileCache(root));
            settings.setImageStoreMode(ImageStoreMode.CACHE);

            String tempFileName = fileNameCache.hashCode()+".tmp";

            DocumentTranslatorUtil.Output output = DocumentTranslatorUtil.provideOutput(openDocument, settings, tempFileName + "-", ".html");



            try {
                translator.translate(openDocument, output.getWriter(), settings);
            } finally {
                output.getWriter().close();
            }
            documentFile.close();

            LOG.d("OdtContext create", cacheFile.getPath());


            final File rawHtml = new File(root, tempFileName + "-0.html");
            final File part = new File(cacheFile.getPath() + ".part");
            boolean ok = false;
            try {
                FileInputStream in = new FileInputStream(rawHtml);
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
            if (!ok && rawHtml.isFile() && rawHtml.length() > 0) {
                // hyphenation failed: the raw translated HTML is valid
                return openTextDoc(fileName, rawHtml.getPath(), password);
            }

        } catch (Exception e) {
            LOG.e(e);
        }

        return openTextDoc(fileName, cacheFile.getPath(), password);
    }

}
