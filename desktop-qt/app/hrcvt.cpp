#include "hrcvt.h"
#include "hr_bridge.h"

#include <windows.h> /* P1：GB18030 MultiByteToWideChar */
#include "hrpaths.h"

#include <QCryptographicHash>
#include <QCollator>
#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QDirIterator>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QMutex>
#include <QMutexLocker>
#include <QProcess>
#include <QReadWriteLock>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QSharedPointer>
#include <QSettings> /* v0.104.0：convCacheMB */
#include <QStringList>
#include <QThread>
#include <QVector>
#include <algorithm> /* v0.104.0：convCacheTrim sort */
#include <string>    /* P1：std::wstring */

namespace hr
{

/* ---------------------------------------------------------------------------
 * 2026-12-03（B9-NEW-05/B9-03）：转换与缓存裁剪的并发闸门。
 * 各转换函数持读锁并发执行；convCacheTrim 持写锁且 tryLock 失败即跳过，
 * 避免裁剪线程删掉另一线程正在生成/读取的产物。
 * 同一缓存 key 另有一把分片互斥锁，串行化"同书"的重复转换。
 * ------------------------------------------------------------------------- */
static QReadWriteLock g_convGate;
static QMutex g_convMapMu;
static QHash<QString, QSharedPointer<QMutex>> g_convLocks;

static QSharedPointer<QMutex> convLockFor(const QString &key)
{
    QMutexLocker lock(&g_convMapMu);
    QHash<QString, QSharedPointer<QMutex>>::iterator it = g_convLocks.find(key);
    if (it == g_convLocks.end())
        it = g_convLocks.insert(key, QSharedPointer<QMutex>::create());
    return it.value();
}

/* 统一原子写：写临时文件 + 提交改名；失败不留半截产物（B9-03）。
 * QSaveFile 在 Windows 上走 MoveFileEx 语义，崩溃/磁盘满不会污染既有缓存。 */
static bool writeFileAtomic(const QString &dest, const QByteArray &data)
{
    QSaveFile sf(dest);
    if (!sf.open(QIODevice::WriteOnly)) return false;
    const bool ok = (sf.write(data) == data.size());
    if (!ok)
    {
        sf.cancelWriting();
        return false;
    }
    return sf.commit();
}

static QString cvtCacheDir()
{
    const QDir d(dataDir() + "/cache/convert");
    if (!d.exists()) QDir().mkpath(d.absolutePath());
    return d.absolutePath();
}

/* 缓存键 = 绝对路径#大小#mtime 的 MD5 前 12 位（Java 版 hashCode 同思路，本版自洽即可） */
static QString cvtKey(const QString &src)
{
    const QFileInfo fi(src);
    const QString seed = fi.absoluteFilePath() + "#" + QString::number(fi.size()) + "#" +
                         QString::number(fi.lastModified().toMSecsSinceEpoch());
    return QString::fromLatin1(
        QCryptographicHash::hash(seed.toUtf8(), QCryptographicHash::Md5).toHex().left(12));
}

static QByteArray readHead(const QString &path, int n)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly)) return QByteArray();
    return f.read(n);
}

/* mobitool 定位：发行包 exe 同级 tools/ / exe 同级 / 开发树 prebuilt/
 * （2026-12-03 B9-07：删除"工作目录 tools/"候选，避免不可信 CWD 劫持） */
static QString findMobitool()
{
    const QString exe = QString::fromLatin1("mobitool.exe");
    const QDir appDir = QCoreApplication::applicationDirPath();
    const QStringList cands = {
        appDir.filePath(QString::fromLatin1("tools/") + exe),
        appDir.filePath(exe),
        QDir(appDir.filePath(QString::fromLatin1("../..")))
            .filePath(QString::fromLatin1("prebuilt/windows/x86_64/tools/") + exe),
    };
    for (const QString &c : cands)
        if (QFileInfo(c).isFile()) return c;
    return QString();
}

/* azw3(KF8) / >8MB KF7 → mobitool 转 EPUB（Azw3Convert.convertedEpub 同语义；失败回落 null）
 * 2026-12-03：改按 key 分片锁（B9-NEW-08），临时目录产出成功后才原子切入 outDir（B9-03）。 */
static QString azw3Convert(const QString &src, bool force)
{
    const QFileInfo fi(src);
    const QString key = cvtKey(src);
    QSharedPointer<QMutex> lk = convLockFor(QString::fromLatin1("azw3:") + key);
    QMutexLocker lock(lk.data());
    QReadLocker gate(&g_convGate);
    const QString outDir = cvtCacheDir() + QString::fromLatin1("/azw3-") + key;
    const QString epub = outDir + QString::fromLatin1("/") + fi.completeBaseName() +
                         QString::fromLatin1(".epub");
    if (!force && QFileInfo(epub).isFile() && QFileInfo(epub).size() > 0) return epub;
    const QString tool = findMobitool();
    if (tool.isEmpty())
    {
        evt(QString::fromLatin1("azw3_no_tool"));
        return QString();
    }
    const qint64 t0 = QDateTime::currentMSecsSinceEpoch();
    const QString tmpDir = outDir + QString::fromLatin1(".tmp") +
                           QString::number((qulonglong)QThread::currentThreadId());
    QDir(tmpDir).removeRecursively();
    QDir().mkpath(tmpDir);
    QProcess p;
    p.start(tool, QStringList() << QString::fromLatin1("-e") << QString::fromLatin1("-o")
                                << tmpDir << QDir::toNativeSeparators(fi.absoluteFilePath()));
    if (!p.waitForStarted(10000) || !p.waitForFinished(120000))
    {
        p.kill();
        p.waitForFinished(3000); /* 等进程真正退出再删——mobitool 仍握着输出文件时删除失败 */
        QDir(tmpDir).removeRecursively();
        evt(QString::fromLatin1("azw3_convert_fail"), QString::fromLatin1("timeout/start"));
        return QString();
    }
    const int rc = p.exitCode();
    const QString outTxt = QString::fromLocal8Bit(p.readAllStandardOutput() +
                                                  p.readAllStandardError());
    const QString tmpEpub = tmpDir + QString::fromLatin1("/") + fi.completeBaseName() +
                            QString::fromLatin1(".epub");
    if (p.exitStatus() != QProcess::NormalExit || rc != 0 || !QFileInfo(tmpEpub).isFile() ||
        QFileInfo(tmpEpub).size() <= 0)
    {
        QDir(tmpDir).removeRecursively();
        evt(QString::fromLatin1("azw3_convert_fail"),
            QString::fromLatin1("rc=%1 status=%2 %3")
                .arg(rc).arg((int)p.exitStatus()).arg(outTxt.left(160)));
        return QString();
    }
    QDir(outDir).removeRecursively();
    if (!QDir().rename(tmpDir, outDir))
    {
        /* 目录改名失败（杀软/索引器占用）：退化为单文件改名，仍保证目标完整 */
        QDir().mkpath(outDir);
        if (!QFile::rename(tmpEpub, epub) || QFileInfo(epub).size() <= 0)
        {
            QDir(tmpDir).removeRecursively();
            QDir(outDir).removeRecursively();
            evt(QString::fromLatin1("azw3_convert_fail"), QString::fromLatin1("rename"));
            return QString();
        }
        QDir(tmpDir).removeRecursively();
    }
    evt(QString::fromLatin1("azw3_convert"),
        QString::fromLatin1("%1ms size=%2")
            .arg(QDateTime::currentMSecsSinceEpoch() - t0)
            .arg(QFileInfo(epub).size()));
    return epub;
}

/* doc → DocBook XML（hr_qt_doc_to_html，antiword 编入 dll）包 HTML（DocConvert 同语义） */
static QString docConvert(const QString &src, bool force)
{
    static QMutex mu;
    QMutexLocker lock(&mu); /* DocConvert.@Synchronized 同款 */
    QReadLocker gate(&g_convGate);
    const QFileInfo fi(src);
    const QString key = cvtKey(src);
    const QString out = cvtCacheDir() + QString::fromLatin1("/doc-") + key +
                        QString::fromLatin1(".html");
    if (!force && QFileInfo(out).isFile() && QFileInfo(out).size() > 0) return out;
    const qint64 t0 = QDateTime::currentMSecsSinceEpoch();
    const QString tmp = cvtCacheDir() + QString::fromLatin1("/doc-") + key +
                        QString::fromLatin1(".xml");
    QFile::remove(tmp);
    const QByteArray inU = fi.absoluteFilePath().toUtf8();
    const QByteArray outU = tmp.toUtf8();
    const int rc = hr_qt_doc_to_html(inU.constData(), outU.constData());
    QString body;
    if (rc == 1)
    {
        QFile f(tmp);
        if (f.open(QIODevice::ReadOnly)) body = QString::fromUtf8(f.readAll());
    }
    QFile::remove(tmp); /* 无条件清理：转换失败/写盘失败也不留残缺 .xml（B9-NEW-08） */
    if (body.trimmed().isEmpty())
    {
        evt(QString::fromLatin1("doc_convert_fail"), QString::fromLatin1("ext=doc rc=%1").arg(rc));
        return QString();
    }
    const QString html = QString::fromLatin1(
        "<!DOCTYPE html><html><head><meta charset=\"utf-8\"></head><body>") + body +
        QString::fromLatin1("</body></html>");
    if (!writeFileAtomic(out, html.toUtf8())) return QString();
    evt(QString::fromLatin1("doc_convert_ok"),
        QString::fromLatin1("ext=doc ms=%1 size=%2")
            .arg(QDateTime::currentMSecsSinceEpoch() - t0)
            .arg(QFileInfo(out).size()));
    return out;
}

/* docx/odt/rtf → HTML（hr_qt_office 三转换，片段包 HTML；批次三 v0.61.0） */
static QString officeConvert(const QString &src, const QString &kind, bool force)
{
    static QMutex mu;
    QMutexLocker lock(&mu);
    QReadLocker gate(&g_convGate);
    const QFileInfo fi(src);
    const QString key = cvtKey(src);
    const QString out = cvtCacheDir() + QString::fromLatin1("/") + kind +
                        QString::fromLatin1("-") + key + QString::fromLatin1(".html");
    if (!force && QFileInfo(out).isFile() && QFileInfo(out).size() > 0) return out;
    /* 2026-12-03（B9-NEW-06）：RTF 转换只接受真 RTF（前导空白/BOM 后的 {\rtf 魔数），
     * 否则任意二进制都会被包成 <p> 垃圾并永久进缓存。 */
    if (kind == QString::fromLatin1("rtf"))
    {
        const QByteArray head = readHead(src, 512);
        int i = head.startsWith("\xEF\xBB\xBF") ? 3 : 0;
        while (i < head.size() &&
               (head[i] == ' ' || head[i] == '\t' || head[i] == '\r' || head[i] == '\n'))
            i++;
        if (head.mid(i, 5) != QByteArray("{\\rtf"))
        {
            evt(QString::fromLatin1("office_not_rtf"),
                QString::fromLatin1("kind=rtf path=%1").arg(src.left(80)));
            return QString();
        }
    }
    const qint64 t0 = QDateTime::currentMSecsSinceEpoch();
    const QString tmp = cvtCacheDir() + QString::fromLatin1("/") + kind +
                        QString::fromLatin1("-") + key + QString::fromLatin1(".frag");
    QFile::remove(tmp);
    const QByteArray inU = fi.absoluteFilePath().toUtf8();
    const QByteArray outU = tmp.toUtf8();
    int rc = 0;
    if (kind == QString::fromLatin1("docx"))
        rc = hr_qt_docx_to_html(inU.constData(), outU.constData());
    else if (kind == QString::fromLatin1("odt"))
        rc = hr_qt_odt_to_html(inU.constData(), outU.constData());
    else
        rc = hr_qt_rtf_to_html(inU.constData(), outU.constData());
    QString body;
    if (rc == 1)
    {
        QFile f(tmp);
        if (f.open(QIODevice::ReadOnly)) body = QString::fromUtf8(f.readAll());
    }
    QFile::remove(tmp); /* 无条件清理（B9-NEW-08） */
    if (body.trimmed().isEmpty())
    {
        evt(QString::fromLatin1("office_convert_fail"),
            QString::fromLatin1("kind=%1 rc=%2").arg(kind).arg(rc));
        return QString();
    }
    const QString html = QString::fromLatin1(
        "<!DOCTYPE html><html><head><meta charset=\"utf-8\"></head><body>") + body +
    QString::fromLatin1("</body></html>");
    if (!writeFileAtomic(out, html.toUtf8())) return QString();
    evt(QString::fromLatin1("office_convert_ok"),
        QString::fromLatin1("kind=%1 ms=%2 size=%3")
            .arg(kind).arg(QDateTime::currentMSecsSinceEpoch() - t0).arg(QFileInfo(out).size()));
    return out;
}

/* P1 适配（B1）：TXT 编码——BOM/UTF-8 校验/GB18030 转码副本（对齐 WIN TxtDecode）。
 * 2026-12-03（B9-04）：按 RFC 3629 严格校验，并补无 BOM UTF-16 启发式。 */
static bool txtLooksUtf8(const QByteArray &b)
{
    int i = 0;
    const int n = b.size();
    while (i < n)
    {
        const unsigned char c = (unsigned char)b[i];
        int len = 0;
        unsigned int cp = 0;
        if (c == 0) return false; /* NUL：不是 UTF-8 文本（多半是 UTF-16/二进制） */
        if (c < 0x80)
        {
            i++;
            continue;
        }
        else if ((c & 0xE0) == 0xC0)
        {
            len = 2;
            cp = c & 0x1F;
        }
        else if ((c & 0xF0) == 0xE0)
        {
            len = 3;
            cp = c & 0x0F;
        }
        else if ((c & 0xF8) == 0xF0)
        {
            len = 4;
            cp = c & 0x07;
        }
        else
            return false; /* 0x80..0xBF 裸尾字节 / 0xF8..0xFF */
        if (i + len > n) return false;
        for (int k = 1; k < len; k++)
        {
            const unsigned char cc = (unsigned char)b[i + k];
            if ((cc & 0xC0) != 0x80) return false;
            cp = (cp << 6) | (cc & 0x3F);
        }
        if ((len == 2 && cp < 0x80) || (len == 3 && cp < 0x800) ||
            (len == 4 && cp < 0x10000) || cp > 0x10FFFF ||
            (cp >= 0xD800 && cp <= 0xDFFF))
            return false; /* overlong / 代理区 / >U+10FFFF */
        i += len;
    }
    return true;
}

/* 无 BOM UTF-16 启发式：返回 1=LE, 2=BE, 0=非 UTF-16。
 * UTF-8/GBK 文本不会出现 0x00；偶/奇位零字节显著偏置即判 UTF-16。 */
static int txtSniffUtf16(const QByteArray &b)
{
    if (b.size() < 4 || (b.size() & 1)) return 0;
    const int n = qMin(b.size(), 4096) & ~1;
    int zeroEven = 0, zeroOdd = 0;
    for (int i = 0; i + 1 < n; i += 2)
    {
        if ((unsigned char)b[i] == 0) zeroEven++;
        if ((unsigned char)b[i + 1] == 0) zeroOdd++;
    }
    const int pairs = n / 2;
    if (pairs < 2) return 0;
    const int zeros = zeroEven + zeroOdd;
    if (zeros * 4 < pairs) return 0; /* 零字节太少，不像 UTF-16 文本 */
    if (zeroOdd > zeroEven * 2) return 1; /* 高字节在奇数位 = 小端 */
    if (zeroEven > zeroOdd * 2) return 2; /* 高字节在偶数位 = 大端 */
    return 0;
}

static QString txtConvert(const QString &path, bool force)
{
    const QFileInfo fi(path);
    const QString key = cvtKey(path); /* B9-04：统一键（绝对路径#大小#mtime） */
    QSharedPointer<QMutex> lk = convLockFor(QString::fromLatin1("txt:") + key);
    QMutexLocker lock(lk.data());
    QReadLocker gate(&g_convGate);
    const QString ext = fi.suffix().toLower();
    const bool nativeTxt = (ext == QString::fromLatin1("txt") ||
                            ext == QString::fromLatin1("md"));
    const QString dir = dataDir() + QString::fromLatin1("/cache/txt");
    const QString dest = dir + "/" + key.left(12) + QString::fromLatin1(".txt");
    /* 缓存命中先于整本读盘（B9-NEW-08），且 0 字节文件不算命中（B9-03） */
    if (!force && QFileInfo(dest).isFile() && QFileInfo(dest).size() > 0) return dest;

    QFile f(path);
    if (!f.open(QIODevice::ReadOnly)) return nativeTxt ? path : QString();
    const QByteArray all = f.readAll();
    f.close();
    if (all.isEmpty()) return nativeTxt ? path : QString();

    int enc = 0; /* 0=utf-8, 1=utf-16le, 2=utf-16be, 3=gb18030 */
    int off = 0;
    if (all.startsWith("\xEF\xBB\xBF"))
        off = 3;
    else if (all.startsWith("\xFF\xFE"))
    {
        enc = 1;
        off = 2;
    }
    else if (all.startsWith("\xFE\xFF"))
    {
        enc = 2;
        off = 2;
    }
    else if (txtLooksUtf8(all))
        enc = 0;
    else
    {
        const int u = txtSniffUtf16(all);
        if (u == 1)
        {
            enc = 1;
        }
        else if (u == 2)
        {
            enc = 2;
        }
        else
            enc = 3;
    }
    /* UTF-8 原生 txt/md：引擎直读，不落副本 */
    if (enc == 0 && nativeTxt) return path;

    QString text;
    if (enc == 1 || enc == 2)
    {
        const int nU = (all.size() - off) / 2;
        if (nU <= 0) return nativeTxt ? path : QString();
        const ushort *u = reinterpret_cast<const ushort *>(all.constData() + off);
        if (enc == 2)
        {
            QVector<ushort> sw(nU);
            for (int i = 0; i < nU; i++) sw[i] = (ushort)(((u[i] << 8) & 0xFF00) | (u[i] >> 8));
            text = QString::fromUtf16(sw.constData(), nU);
        }
        else
            text = QString::fromUtf16(u, nU);
    }
    else if (enc == 3)
    {
        /* GB18030（54936，向下兼容 GBK/GB2312）→ UTF-16 */
        std::wstring ws;
        const int src = all.size();
        if (src > 0)
        {
            const int need = MultiByteToWideChar(54936, 0, all.constData(), src, nullptr, 0);
            if (need > 0)
            {
                ws.resize(need);
                MultiByteToWideChar(54936, 0, all.constData(), src, &ws[0], need);
            }
        }
        text = QString::fromStdWString(ws);
    }
    else
        text = QString::fromUtf8(all.constData() + off, all.size() - off);

    if (text.isEmpty()) return nativeTxt ? path : QString();
    QDir().mkpath(dir);
    if (!writeFileAtomic(dest, text.toUtf8())) return nativeTxt ? path : QString();
    const char *cs = enc == 1 ? "utf-16le" : enc == 2 ? "utf-16be"
                     : enc == 3 ? "gb18030" : "utf-8";
    evt(QString::fromLatin1("txt_convert"),
        QString::fromLatin1("cs=%1 size=%2").arg(QString::fromLatin1(cs)).arg(all.size()));
    return dest;
}

/* v0.104.0（P2-11）：转换缓存总量上限（convert+txt+zip 三处；默认 500MB，cache/convCapMB=0 关闭）。
 * v0.106.0（P0-3）：+cache/cbr（unrar 解包图）纳入同一上限。
 * v0.107.0（P2-8）：+cache/covers（封面可按键重建，删除安全）。
 * 按目录项 mtime LRU 删最旧直至回到限额；正被占用文件 Windows 下删除失败自然跳过。
 * 2026-12-03（B9-08/NEW-02/NEW-05）：60s 节流、持写锁、跳过 60s 内活跃项、
 * CBR 的 <key>/<key>.done/<key>.ldir 作为原子单元一起淘汰。 */
static qint64 treeSize(const QString &path)
{
    const QFileInfo fi(path);
    if (!fi.exists()) return 0;
    if (fi.isFile()) return fi.size();
    qint64 t = 0;
    const QFileInfoList fs = QDir(path).entryInfoList(
        QDir::Files | QDir::Dirs | QDir::NoDotAndDotDot | QDir::NoSymLinks);
    for (const QFileInfo &f : fs) t += treeSize(f.absoluteFilePath());
    return t;
}

static void convCacheTrim()
{
    static QMutex stampMu;
    static qint64 lastRun = 0;
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    {
        QMutexLocker sl(&stampMu);
        if (lastRun != 0 && now - lastRun < 60000) return; /* 60s 节流（B9-08） */
    }
    if (!g_convGate.tryLockForWrite()) return; /* 有转换在跑：本轮跳过，不阻塞打开 */
    {
        QMutexLocker sl(&stampMu);
        lastRun = now;
    }
    const qint64 t0 = QDateTime::currentMSecsSinceEpoch();
    const QSettings st(dataDir() + QString::fromLatin1("/qt-prefs.ini"), QSettings::IniFormat);
    const long long capMB = st.value(QString::fromLatin1("cache/convCapMB"), 500).toLongLong();
    if (capMB <= 0)
    {
        g_convGate.unlock();
        return;
    }
    const qint64 cap = capMB * 1024 * 1024;
    const QString roots[] = {
        dataDir() + QString::fromLatin1("/cache/convert"),
        dataDir() + QString::fromLatin1("/cache/txt"),
        dataDir() + QString::fromLatin1("/cache/zip"),
        dataDir() + QString::fromLatin1("/cache/cbr"),
        dataDir() + QString::fromLatin1("/cache/covers"),
    };
    struct Item
    {
        qint64 mtime;
        qint64 size;
        QFileInfo fi;
    };
    QVector<Item> items;
    qint64 total = 0;
    for (int i = 0; i < 5; i++)
    {
        const QDir d(roots[i]);
        if (!d.exists()) continue;
        const QFileInfoList fs = d.entryInfoList(QDir::Files | QDir::Dirs |
                                                 QDir::NoDotAndDotDot | QDir::NoSymLinks);
        for (const QFileInfo &f : fs)
        {
            const qint64 sz = treeSize(f.absoluteFilePath());
            total += sz;
            Item it;
            it.mtime = f.lastModified().toMSecsSinceEpoch();
            it.size = sz;
            it.fi = f;
            items.append(it);
        }
    }
    evt(QString::fromLatin1("conv_trim"),
        QString::fromLatin1("cap=%1 total=%2 items=%3")
            .arg(capMB).arg(total).arg(items.size()));
    if (total <= cap)
    {
        evt(QString::fromLatin1("conv_trim_ms"),
            QString::fromLatin1("ms=%1 items=%2 over=0")
                .arg(QDateTime::currentMSecsSinceEpoch() - t0)
                .arg(items.size()));
        g_convGate.unlock();
        return;
    }
    std::sort(items.begin(), items.end(), [](const Item &a, const Item &b)
              { return a.mtime < b.mtime; }); /* 最旧先删 */
    int del = 0;
    for (const Item &p : items)
    {
        if (total <= cap) break;
        if (now - p.mtime < 60000) continue; /* 活跃项（正在写/刚写完）跳过 */
        const QString fp = p.fi.absoluteFilePath();
        QStringList targets;
        if (p.fi.isDir())
            targets << fp << fp + QString::fromLatin1(".done")
                    << fp + QString::fromLatin1(".ldir");
        else if (fp.endsWith(QString::fromLatin1(".done")) ||
                 fp.endsWith(QString::fromLatin1(".ldir")))
        {
            const QString base = fp.left(fp.size() - 5);
            targets << base << base + QString::fromLatin1(".done")
                    << base + QString::fromLatin1(".ldir");
        }
        else
            targets << fp;
        qint64 removed = 0;
        for (const QString &t : targets)
        {
            const QFileInfo ti(t);
            if (!ti.exists()) continue;
            const qint64 sz = treeSize(t);
            const bool gone = ti.isDir() ? QDir(t).removeRecursively() : QFile::remove(t);
            if (gone) removed += sz;
        }
        if (removed > 0)
        {
            total -= removed;
            del++;
        }
    }
    evt(QString::fromLatin1("conv_trim_ms"),
        QString::fromLatin1("ms=%1 items=%2 over=%3 del=%4")
            .arg(QDateTime::currentMSecsSinceEpoch() - t0)
            .arg(items.size())
            .arg(total > cap ? 1 : 0)
            .arg(del));
    if (del > 0)
        evt(QString::fromLatin1("conv_trim_del"), QString::fromLatin1("n=%1").arg(del));
    g_convGate.unlock();
}

/* ---------- v0.105.0（P1-5）：MHT/MHTML → HTML（MIME 分段解码；图片 base64 内嵌
 * data URI——引擎独立 HTML 只认 data URI 图片，html-parse.c:471）。字符集走
 * MultiByteToWideChar 映射（utf-8/gb18030/big5/shift_jis/euc-kr/1252）。 ---------- */

static int hexv2(char c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static UINT codepageFor(const QByteArray &cs)
{
    const QByteArray c = cs.toLower();
    if (c.contains("gb") || c.contains("936") || c.contains("2312")) return 54936;
    if (c.contains("big5") || c.contains("950")) return 950;
    if (c.contains("shift") || c.contains("sjis") || c.contains("932")) return 932;
    if (c.contains("euc-kr") || c.contains("949") || c.contains("ksc")) return 949;
    if (c.contains("1252") || c.contains("8859-1") || c.contains("latin")) return 1252;
    /* 2026-12-03（B9-06）：KOI8-R/U 是独立代码页，不能映射到 1251 */
    if (c.contains("koi8-u")) return 21866;
    if (c.contains("koi8")) return 20866;
    if (c.contains("1251")) return 1251;
    return 65001; /* utf-8/未知 */
}

/* quoted-printable 解码（=XX 十六进制；行尾孤立 = 软换行） */
/* v0.105.0: MXE Qt5 QByteArray::startsWith 无 CaseSensitivity 重载 */
static bool ciStartsWith(const QByteArray &s, const char *prefix)
{
    const int n = qstrlen(prefix);
    return s.size() >= n && s.left(n).toLower() == QByteArray(prefix).toLower();
}

static QByteArray qpDecode(const QByteArray &in)
{
    QByteArray out;
    out.reserve(in.size());
    for (int i = 0; i < in.size(); ++i)
    {
        const char c = in[i];
        if (c == '=')
        {
            if (i + 2 < in.size() && hexv2(in[i + 1]) >= 0 && hexv2(in[i + 2]) >= 0)
            {
                out += (char)(hexv2(in[i + 1]) * 16 + hexv2(in[i + 2]));
                i += 2;
            }
            else
            {
                /* RFC 2045：软换行 = '=' [ \t]* CR? LF（B9-06） */
                int j = i + 1;
                while (j < in.size() && (in[j] == ' ' || in[j] == '\t')) j++;
                if (j < in.size() && in[j] == '\r')
                {
                    j++;
                    if (j < in.size() && in[j] == '\n') j++;
                    i = j - 1;
                }
                else if (j < in.size() && in[j] == '\n')
                    i = j;
                else if (i == in.size() - 1)
                    ; /* 末尾孤立 = 丢弃 */
                else
                    out += c;
            }
        }
        else
            out += c;
    }
    return out;
}

static void toUtf8Bytes(const QByteArray &body, const QByteArray &cs, QByteArray &out)
{
    const QByteArray c = cs.toLower();
    if (c.contains("utf-8") || c.contains("utf8") || c.isEmpty())
    {
        out = body;
        return;
    }
    const UINT cp = codepageFor(cs);
    if (cp == 65001)
    {
        out = body;
        return;
    }
    const int wn = MultiByteToWideChar(cp, 0, body.constData(), body.size(), NULL, 0);
    if (wn <= 0)
    {
        out = body;
        return;
    }
    std::wstring w((size_t)wn, L'\0');
    MultiByteToWideChar(cp, 0, body.constData(), body.size(), &w[0], wn);
    const int un = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), wn, NULL, 0, NULL, NULL);
    out.resize(un > 0 ? un : 0);
    if (un > 0) WideCharToMultiByte(CP_UTF8, 0, w.c_str(), wn, out.data(), un, NULL, NULL);
}

/* 2026-12-03（B9-NEW-07）：只替换 src/href 属性值与 CSS url() 中的完整图片引用，
 * 绝不对正文做 base 文件名全文 replace（短名如 "1"/"a" 会引爆整篇文档）。 */
static QString mhtInlineImages(const QString &html, const QList<QByteArray> &locs,
                               const QList<QByteArray> &mimes, const QList<QByteArray> &data)
{
    QHash<QString, QString> byLoc, byBase;
    QSet<QString> dupBase;
    for (int i = 0; i < locs.size(); ++i)
    {
        const QString loc = QString::fromUtf8(locs[i]).trimmed();
        if (loc.isEmpty() || data[i].isEmpty()) continue;
        const QString dataUri = QString::fromLatin1("data:") +
                                QString::fromLatin1(mimes[i]) +
                                QString::fromLatin1(";base64,") +
                                QString::fromLatin1(data[i].toBase64());
        byLoc.insert(loc.toLower(), dataUri);
        const int slash = qMax(loc.lastIndexOf('/'), loc.lastIndexOf('\\'));
        const QString base = slash >= 0 ? loc.mid(slash + 1) : loc;
        if (base.isEmpty()) continue;
        const QString b = base.toLower();
        if (byBase.contains(b) && byBase.value(b) != dataUri)
            dupBase.insert(b); /* 同名多图：不做模糊 base 映射 */
        else
            byBase.insert(b, dataUri);
    }
    for (const QString &b : dupBase) byBase.remove(b);
    if (byLoc.isEmpty() && byBase.isEmpty()) return html;

    struct Rep
    {
        int s, e;
        QString v;
    };
    QVector<Rep> reps;
    const QRegularExpression reAttr(
        QString::fromLatin1("(\\b(?:src|href)\\s*=\\s*)([\"'])([^\"']*)\\2"),
        QRegularExpression::CaseInsensitiveOption);
    const QRegularExpression reUrl(
        QString::fromLatin1("(url\\(\\s*)([\"']?)([^)'\"]*)\\2(\\s*\\))"),
        QRegularExpression::CaseInsensitiveOption);
    const QRegularExpression *exprs[2] = {&reAttr, &reUrl};
    for (int k = 0; k < 2; k++)
    {
        QRegularExpressionMatchIterator it = exprs[k]->globalMatch(html);
        while (it.hasNext())
        {
            const QRegularExpressionMatch m = it.next();
            QString val = m.captured(3).trimmed();
            if (val.isEmpty() || val.startsWith(QString::fromLatin1("data:"))) continue;
            const int q = val.indexOf(QLatin1Char('?'));
            if (q > 0) val = val.left(q);
            const int h = val.indexOf(QLatin1Char('#'));
            if (h > 0) val = val.left(h);
            QString hit = byLoc.value(val.toLower());
            if (hit.isEmpty())
            {
                const int slash = qMax(val.lastIndexOf('/'), val.lastIndexOf('\\'));
                const QString base = slash >= 0 ? val.mid(slash + 1) : val;
                if (!base.isEmpty()) hit = byBase.value(base.toLower());
            }
            if (hit.isEmpty()) continue;
            Rep r;
            r.s = m.capturedStart(3);
            r.e = m.capturedEnd(3);
            r.v = hit;
            reps.append(r);
        }
    }
    if (reps.isEmpty()) return html;
    std::sort(reps.begin(), reps.end(), [](const Rep &a, const Rep &b) { return a.s < b.s; });
    QString out;
    int last = 0;
    for (const Rep &r : reps)
    {
        if (r.s < last) continue;
        out += html.mid(last, r.s - last);
        out += r.v;
        last = r.e;
    }
    out += html.mid(last);
    return out;
}

static QString mhtConvert(const QString &src, bool force)
{
    const QString key = cvtKey(src);
    QSharedPointer<QMutex> lk = convLockFor(QString::fromLatin1("mht:") + key);
    QMutexLocker lock(lk.data());
    QReadLocker gate(&g_convGate);
    const QString out = cvtCacheDir() + QString::fromLatin1("/mht-") + key +
                        QString::fromLatin1(".html");
    if (!force && QFileInfo(out).isFile() && QFileInfo(out).size() > 0) return out;
    QFile f(src);
    if (!f.open(QIODevice::ReadOnly)) return QString();
    const QByteArray all = f.readAll();
    f.close();
    if (all.isEmpty()) return QString();
    /* 边界：Content-Type 头里的 boundary="..." */
    QByteArray boundary;
    {
        const QByteArray head = all.left(qMin(all.size(), 8192));
        int b = head.indexOf("boundary=");
        if (b < 0) b = head.indexOf("Boundary=");
        if (b >= 0)
        {
            int s = b + 9;
            while (s < head.size() && (head[s] == '"' || head[s] == ' ')) s++;
            int e = s;
            while (e < head.size() && head[e] != '"' && head[e] != '\r' && head[e] != '\n' &&
                   head[e] != ';')
                e++;
            boundary = head.mid(s, e - s);
        }
    }
    if (boundary.isEmpty()) return QString();
    const QByteArray dash = "--" + boundary;
    struct MhtPart
    {
        QByteArray type, enc, loc, body;
    };
    QList<MhtPart> parts;
    int pos = all.indexOf(dash);
    while (pos >= 0)
    {
        int q = pos + dash.size();
        if (q + 1 < all.size() && all[q] == '-' && all[q + 1] == '-') break; /* 结束边界 */
        const int lineEnd = all.indexOf('\n', pos);
        if (lineEnd < 0) break;
        const int hdrBegin = lineEnd + 1;
        /* 2026-12-03（B9-05）：同时找 CRLF/LF 分隔并取更早者；正文起点 = 分隔符之后 */
        const int crlf2 = all.indexOf("\r\n\r\n", hdrBegin);
        const int lf2 = all.indexOf("\n\n", hdrBegin);
        int bodyBegin = -1;
        int sep = 0;
        if (crlf2 >= 0 && (lf2 < 0 || crlf2 < lf2))
        {
            bodyBegin = crlf2;
            sep = 4;
        }
        else if (lf2 >= 0)
        {
            bodyBegin = lf2;
            sep = 2;
        }
        if (bodyBegin < 0) break;
        const int bodyStart = bodyBegin + sep;
        const QByteArray hdrs = all.mid(hdrBegin, bodyBegin - hdrBegin);
        const int next = all.indexOf(dash, bodyStart);
        int bodyEnd = next >= 0 ? next : all.size();
        while (bodyEnd > bodyStart && (all[bodyEnd - 1] == '\n' || all[bodyEnd - 1] == '\r'))
            bodyEnd--;
        MhtPart part;
        const QList<QByteArray> lines = hdrs.split('\n');
        for (const QByteArray &ln0 : lines)
        {
            const QByteArray ln = ln0.trimmed();
            if (ciStartsWith(ln, "Content-Type:"))
                part.type = ln.mid(13).trimmed();
            else if (ciStartsWith(ln, "Content-Transfer-Encoding:"))
                part.enc = ln.mid(26).trimmed().toLower();
            else if (ciStartsWith(ln, "Content-Location:"))
                part.loc = ln.mid(17).trimmed();
        }
        part.body = all.mid(bodyStart, bodyEnd - bodyStart);
        parts.append(part);
        if (next < 0) break;
        pos = next;
    }

    /* charset 参数单独解析（B9-06：避免 name=/boundary= 里的 "gb"/"latin" 误触发） */
    auto charsetOf = [](const QByteArray &ct) -> QByteArray {
        const int p = ct.toLower().indexOf("charset=");
        if (p < 0) return QByteArray();
        int s = p + 8;
        while (s < ct.size() && (ct[s] == '"' || ct[s] == '\'' || ct[s] == ' ')) s++;
        int e = s;
        while (e < ct.size() && ct[e] != '"' && ct[e] != '\'' && ct[e] != ';' &&
               ct[e] != ' ' && ct[e] != '\r' && ct[e] != '\n')
            e++;
        return ct.mid(s, e - s);
    };

    QByteArray htmlRaw;
    QList<QByteArray> imgLoc, imgMime, imgData;
    for (const MhtPart &p : parts)
    {
        QByteArray body = p.body;
        if (p.enc == "base64")
            body = QByteArray::fromBase64(body);
        else if (p.enc == "quoted-printable")
            body = qpDecode(body);
        if (ciStartsWith(p.type, "text/html") && htmlRaw.isEmpty())
        {
            const QByteArray cs = charsetOf(p.type);
            toUtf8Bytes(body, cs.isEmpty() ? p.type : cs, htmlRaw);
        }
        else if (ciStartsWith(p.type, "image/") && !p.loc.isEmpty() &&
                 !body.isEmpty() && body.size() < 12 * 1024 * 1024)
        {
            imgLoc.append(p.loc);
            {
                const int semi = p.type.indexOf(';');
                imgMime.append((semi >= 0 ? p.type.left(semi) : p.type).trimmed());
            }
            imgData.append(body);
        }
    }
    if (htmlRaw.isEmpty()) return QString();
    QString html = QString::fromUtf8(htmlRaw);
    html = mhtInlineImages(html, imgLoc, imgMime, imgData);
    if (!writeFileAtomic(out, html.toUtf8())) return QString();
    evt(QString::fromLatin1("mht_convert"),
        QString::fromLatin1("parts=%1 imgs=%2 size=%3")
            .arg(parts.size()).arg(imgLoc.size()).arg(html.size()));
    return out;
}

/* ZIP 包内首书解出（cache/zip/<key>/；对齐 WIN ZipBooks）。
 * 2026-12-03（B9-NEW-04）：<key>.done 记录解出文件名实现真缓存命中，
 * 避免每次打开都重新解包覆写、破坏内层缓存与正在阅读的文件。 */
static QString zipConvert(const QString &path, bool forceCacheMiss)
{
    const QString key = cvtKey(path);
    QSharedPointer<QMutex> lk = convLockFor(QString::fromLatin1("zip:") + key);
    QMutexLocker lock(lk.data());
    QReadLocker gate(&g_convGate);
    const QString dir = dataDir() + QString::fromLatin1("/cache/zip/") + key;
    const QString done = dir + QString::fromLatin1(".done");
    QString out = path;
    if (!forceCacheMiss && QFileInfo(done).isFile() && QDir(dir).exists())
    {
        QFile df(done);
        if (df.open(QIODevice::ReadOnly))
        {
            const QString nm = QString::fromUtf8(df.readAll()).trimmed();
            if (!nm.isEmpty() && !nm.contains(QLatin1Char('/')) &&
                !nm.contains(QLatin1Char('\\')) && !nm.contains(QString::fromLatin1("..")))
            {
                const QString f = dir + "/" + nm;
                if (QFileInfo(f).isFile() && QFileInfo(f).size() > 0) out = f;
            }
        }
    }
    if (out == path)
    {
        if (forceCacheMiss)
        {
            QDir(dir).removeRecursively();
            QFile::remove(done);
        }
        QDir().mkpath(dir);
        char name[512] = {0};
        if (hr_qt_zip_first_book(
                path.toUtf8().constData(),
                "pdf,epub,mobi,azw,azw3,prc,fb2,txt,md,cbz,xps,html,htm,docx,doc,rtf,odt,"
                "djvu,mht,mhtml",
                dir.toUtf8().constData(), name, sizeof name) == 0 && name[0])
        {
            const QString f = dir + "/" + QString::fromUtf8(name);
            if (QFileInfo(f).isFile() && QFileInfo(f).size() > 0)
            {
                out = f;
                writeFileAtomic(done, QByteArray(name));
            }
        }
    }
    if (out != path)
    {
        /* v1.15.13：包内首书若自身需要转换（GBK 文本/大 mobi/doc 系/mht）同样走转换层 */
        const QString iext = QFileInfo(out).suffix().toLower();
        if (QStringList{"txt", "md", "mobi", "azw", "azw3", "prc", "doc", "docx", "rtf",
                        "odt", "mht", "mhtml"}
                .contains(iext))
            out = openablePath(out, forceCacheMiss);
    }
    return out;
}

/* CBR → 解包全部图片到 <key>/，生成 <key>.ldir 容器 XML 交引擎直开。
 * 2026-12-03：失败/空结果不写 .ldir/.done、force 时三件套一起清（B9-01/NEW-02），
 * 递归收集子目录图片并按自然序排页（B9-NEW-03）。 */
static QString cbrConvert(const QString &path, bool forceCacheMiss)
{
    const QString key = cvtKey(path);
    QSharedPointer<QMutex> lk = convLockFor(QString::fromLatin1("cbr:") + key);
    QMutexLocker lock(lk.data());
    QReadLocker gate(&g_convGate);
    const QString dir = dataDir() + QString::fromLatin1("/cache/cbr/") + key;
    const QString done = dir + QString::fromLatin1(".done");
    const QString xml = dir + QString::fromLatin1(".ldir");
    bool extracted = false;
    if (!forceCacheMiss && QFileInfo(done).isFile() && QDir(dir).exists())
        extracted = true;
    else
    {
        QFile::remove(done);
        QFile::remove(xml);
        QDir(dir).removeRecursively();
        QDir().mkpath(dir);
        char nm[64] = {0};
        const int rrc = hr_qt_rar_extract(path.toUtf8().constData(),
                                          dir.toUtf8().constData(), nm, sizeof nm);
        if (rrc == 0)
            extracted = true;
        else
        {
            evt(QString::fromLatin1("cbr_extract_fail"),
                QString::fromLatin1("path=%1 rc=%2 dir=%3")
                    .arg(path.left(80)).arg(rrc).arg(QString::fromLatin1(nm)));
            QDir(dir).removeRecursively(); /* 半截图片集不得复用 */
        }
    }
    if (!extracted) return path;

    QStringList rels;
    QDirIterator it(dir, QDir::Files | QDir::NoSymLinks, QDirIterator::Subdirectories);
    while (it.hasNext())
    {
        it.next();
        const QString e2 = QFileInfo(it.fileName()).suffix().toLower();
        if (e2 == QString::fromLatin1("png") || e2 == QString::fromLatin1("jpg") ||
            e2 == QString::fromLatin1("jpeg") || e2 == QString::fromLatin1("gif") ||
            e2 == QString::fromLatin1("bmp") || e2 == QString::fromLatin1("webp") ||
            e2 == QString::fromLatin1("tif") || e2 == QString::fromLatin1("tiff"))
            rels << QDir(dir).relativeFilePath(it.filePath());
    }
    QCollator coll;
    coll.setNumericMode(true);
    std::sort(rels.begin(), rels.end(),
              [&coll](const QString &a, const QString &b) { return coll.compare(a, b) < 0; });
    if (rels.isEmpty())
    {
        /* 解包"成功"但一张图片也没有：同样判失败，避免 .done 把书永久锁死 */
        evt(QString::fromLatin1("cbr_no_images"),
            QString::fromLatin1("path=%1").arg(path.left(80)));
        QDir(dir).removeRecursively();
        QFile::remove(done);
        QFile::remove(xml);
        return path;
    }
    QByteArray xb;
    xb += "<container count=\"" + QByteArray::number(rels.size()) + "\">\n";
    for (const QString &rel : rels)
    {
        QString p = dir + QLatin1Char('/') + rel;
        p.replace(QLatin1Char('&'), QString::fromLatin1("&amp;"));
        p.replace(QLatin1Char('<'), QString::fromLatin1("&lt;"));
        p.replace(QLatin1Char('>'), QString::fromLatin1("&gt;"));
        p.replace(QLatin1Char('"'), QString::fromLatin1("&quot;"));
        xb += "<item path=\"" + p.toUtf8() + "\" />\n";
    }
    xb += "</container>\n";
    if (!writeFileAtomic(xml, xb)) return path;
    writeFileAtomic(done, QByteArray("ok", 2)); /* 最后写完成标记；失败则下次重解 */
    evt(QString::fromLatin1("cbr_ldir"), QString::fromLatin1("n=%1").arg(rels.size()));
    return xml;
}

static QString openablePathInner(const QString &path, bool forceCacheMiss)
{
    const QString ext = QFileInfo(path).suffix().toLower();
    QString out = path;
    const qint64 tcv0 = QDateTime::currentMSecsSinceEpoch();
    QString route; /* v0.107.1：卡顿定位——转换分路由计时 */
    /* P1 适配（B1）：TXT 编码检测（GBK/Big5/UTF-16 直开必乱码）；v0.103.0：md 同通道 */
    if (ext == QString::fromLatin1("txt") || ext == QString::fromLatin1("md"))
    {
        route = QString::fromLatin1("txt");
        const QString c = txtConvert(path, forceCacheMiss);
        if (!c.isEmpty()) out = c;
    }
    else if (ext == QString::fromLatin1("zip"))
    {
        route = QString::fromLatin1("zip");
        out = zipConvert(path, forceCacheMiss);
    }
    else if (ext == QString::fromLatin1("cbr"))
    {
        route = QString::fromLatin1("cbr");
        out = cbrConvert(path, forceCacheMiss);
    }
    else if (ext == QString::fromLatin1("mht") || ext == QString::fromLatin1("mhtml"))
    {
        route = QString::fromLatin1("mht");
        const QString c = mhtConvert(path, forceCacheMiss);
        if (!c.isEmpty()) out = c;
    }
    else if (ext == QString::fromLatin1("azw3"))
    {
        route = QString::fromLatin1("azw3");
        const QString c = azw3Convert(path, forceCacheMiss);
        if (!c.isEmpty()) out = c;
    }
    else if (ext == QString::fromLatin1("mobi") || ext == QString::fromLatin1("azw") ||
             ext == QString::fromLatin1("prc"))
    {
        route = QString::fromLatin1("mobi");
        /* v0.107.1：size() 读不到（W: 等云盘占位文件返回 0）也尝试转换——
         * 转换有缓存且失败回落直开，安全；否则大书被 size 未知卡在慢直开路径 */
        const qint64 msz = QFileInfo(path).size();
        if (msz > 8LL * 1024 * 1024 || msz == 0)
        {
            /* 大体积 KF7：htdoc 单章"整书排版才能出第一页"是大书天花板（v0.27.0 同款决策） */
            const QString c = azw3Convert(path, forceCacheMiss);
            if (!c.isEmpty()) out = c;
        }
    }
    else if (ext == QString::fromLatin1("doc"))
    {
        route = QString::fromLatin1("doc");
        QString c = docConvert(path, forceCacheMiss);
        if (c.isEmpty())
        {
            /* v0.105.0（P1-3）：doc 回退链（对齐安卓 DocContext：antiword 失败→按 RTF 解→TXT）
             * 2026-12-03（B9-NEW-06）：按文件头选回退——PK 当 docx、{\rtf 才走 RTF、
             * 文本才落 TXT；UTF-8 文本也写 .txt 副本（引擎不认 .doc 扩展名）。 */
            const QByteArray head = readHead(path, 512);
            if (head.startsWith("PK\x03\x04"))
                c = officeConvert(path, QString::fromLatin1("docx"), forceCacheMiss);
            if (c.isEmpty())
            {
                int i = head.startsWith("\xEF\xBB\xBF") ? 3 : 0;
                while (i < head.size() && (head[i] == ' ' || head[i] == '\t' ||
                                           head[i] == '\r' || head[i] == '\n'))
                    i++;
                if (head.mid(i, 5) == QByteArray("{\\rtf"))
                    c = officeConvert(path, QString::fromLatin1("rtf"), forceCacheMiss);
            }
            if (c.isEmpty())
            {
                bool textual = !head.isEmpty() && !head.contains('\0');
                int ctrl = 0;
                for (int i = 0; textual && i < head.size(); i++)
                {
                    const unsigned char u = (unsigned char)head[i];
                    if (u < 0x09 || (u > 0x0D && u < 0x20)) ctrl++;
                }
                if (ctrl * 20 >= head.size()) textual = false;
                if (textual) c = txtConvert(path, forceCacheMiss);
            }
            if (!c.isEmpty())
                evt(QString::fromLatin1("doc_fallback"),
                    QString::fromLatin1("path=%1").arg(path.left(80)));
        }
        if (!c.isEmpty()) out = c;
    }
    else if (ext == QString::fromLatin1("docx") || ext == QString::fromLatin1("odt") ||
             ext == QString::fromLatin1("rtf"))
    {
        route = QString::fromLatin1("office");
        const QString c = officeConvert(path, ext, forceCacheMiss);
        if (!c.isEmpty()) out = c;
    }
    if (!route.isEmpty())
        evt(QString::fromLatin1("conv_route"),
            QString::fromLatin1("fmt=%1 ms=%2 converted=%3")
                .arg(route)
                .arg(QDateTime::currentMSecsSinceEpoch() - tcv0)
                .arg(out == path ? 0 : 1));
    return out; /* v0.106.0：去掉落盘后二次裁剪（每开一本书只跑一轮） */
}

QString openablePath(const QString &path, bool forceCacheMiss)
{
    convCacheTrim(); /* v0.104.0：进转换前先收旧缓存（60s 节流，B9-08） */
    return openablePathInner(path, forceCacheMiss);
}

QString openablePath(const QString &path)
{
    return openablePath(path, false);
}

} // namespace hr
