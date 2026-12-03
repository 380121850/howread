#include "hrbcache.h"
#include "hrpaths.h"

#include <QDateTime>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QSaveFile>
#include <QThread>
#include <QWaitCondition>
#include <algorithm> /* v0.105.0 */
#include <atomic>
#include <memory>

namespace hr
{

static constexpr long long kPerBookCap = 512LL * 1024 * 1024;

/* v1.2026.12（B8-03/B8-10）：块缓存全部可变状态。
 * 由 shared_ptr 托管：Worker 线程自持一份，宿主析构后仍可安全跑完再释放。 */
struct BlockCacheStore::Shared
{
    QString dir;
    long long size = 0;
    int blockSize = 4096;
    int blockCount = 1;
    long long memLimit = 0;
    int fillThreads = 1;
    BlockCacheStore::Fetcher fetch;

    QVector<quint8> flags; /* 1=有块（内存或盘） */
    QHash<int, QByteArray> mem;
    QList<int> memOrder;
    QSet<int> ramOnly;
    QSet<int> inflight;

    long long diskBytes = -1;
    int depthFwd = 8;
    int depthBack = 4;

    std::atomic<bool> fullyCached{false};
    std::atomic<bool> fillWhole{true};
    std::atomic<bool> bgDead{false};
    std::atomic<bool> warmTailReq{false};
    std::atomic<bool> hold{false};
    std::atomic<long long> holdAt{0};
    std::atomic<long long> windowAt{-1};
    std::atomic<bool> stop{false};

    mutable QMutex mu; /* 保护 flags/mem/memOrder/ramOnly/inflight/diskBytes/depth */
    QWaitCondition cv; /* 同块并发取数：等待他人完成，避免重复网络请求 */
};

class BlockCacheStore::Worker : public QThread
{
public:
    std::shared_ptr<Shared> st;
    explicit Worker(std::shared_ptr<Shared> s) : QThread(), st(std::move(s)) {}
    void run() override { BlockCacheStore::workerMain(st); }
};

BlockCacheStore::BlockCacheStore(const QString &key, long long size, int blockSize,
                                 Fetcher fetcher, long long memLimitBytes, int fillThreads)
    : m_st(std::make_shared<Shared>())
{
    Shared &st = *m_st;
    st.size = size;
    st.blockSize = blockSize > 0 ? blockSize : 4096;
    st.fetch = std::move(fetcher);
    st.memLimit = memLimitBytes;
    st.fillThreads = qBound(1, fillThreads, 8);
    QDir root(hr::dataDir() + "/cache/remote-blocks");
    st.dir = root.filePath(key);
    QDir().mkpath(st.dir);
    st.blockCount = (int)((st.size + st.blockSize - 1) / st.blockSize);
    if (st.blockCount < 1) st.blockCount = 1;
    const int depth = (int)(st.memLimit / st.blockSize);
    st.depthFwd = qMax(1, depth * 60 / 100);
    st.depthBack = qMax(1, depth - st.depthFwd);
    st.flags.resize(st.blockCount);
    /* 磁盘位图恢复（blocks.bin：每块 1 字节） */
    QFile bf(st.dir + "/blocks.bin");
    if (bf.open(QIODevice::ReadOnly))
    {
        const QByteArray bits = bf.read(st.blockCount);
        for (int i = 0; i < bits.size() && i < st.blockCount; i++)
            st.flags[i] = (quint8)bits[i];
    }
    int have = 0;
    for (int i = 0; i < st.blockCount; i++) have += st.flags[i] ? 1 : 0;
    st.fullyCached.store(have == st.blockCount);
    st.hold.store(true); /* v0.111.0：prefillEnds 预取优先（认领头/尾后放行），超时自解 */
    st.holdAt.store(QDateTime::currentMSecsSinceEpoch());
    evt("rc_cache", QString("blocks=%1 bs=%2 threads=%3 have=%4")
            .arg(st.blockCount).arg(st.blockSize).arg(st.fillThreads).arg(have));
    startWorker();
}

BlockCacheStore::~BlockCacheStore()
{
    stopWorker();
}

long long BlockCacheStore::totalSize() const { return m_st->size; }
bool BlockCacheStore::fullyCached() const { return m_st->fullyCached.load(); }
void BlockCacheStore::setFillWhole(bool on) { m_st->fillWhole.store(on); }
QString BlockCacheStore::dirPath() const { return m_st->dir; }
int BlockCacheStore::blockSizeFor() const { return m_st->blockSize; }

int BlockCacheStore::blockAt(const Shared &st, long long pos)
{
    return (int)(pos / st.blockSize);
}

QByteArray BlockCacheStore::blockFromDisk(const Shared &st, int idx)
{
    const long long pos = (long long)idx * st.blockSize;
    const int expected = (int)qMin<long long>(st.blockSize, st.size - pos);
    QFile f(st.dir + QString("/b%1.bin").arg(idx));
    if (!f.open(QIODevice::ReadOnly)) return QByteArray();
    const QByteArray d = f.readAll();
    if (d.size() != expected) return QByteArray(); /* 半块/超长块一律判缺失 */
    return d;
}

/* v0.105.0: CRC32(0xEDB88320 查表;对齐安卓 crc.bin 语义)
 * 2026-12-03（B8-10）：表改 C++11 静态初始化，消除多线程首次调用的数据竞争。 */
static quint32 crc32Of(const QByteArray &d)
{
    static const QVector<quint32> tbl = []() {
        QVector<quint32> t(256);
        for (quint32 i = 0; i < 256; i++)
        {
            quint32 c = i;
            for (int k = 0; k < 8; k++) c = (c & 1) ? (0xEDB88320u ^ (c >> 1)) : (c >> 1);
            t[(int)i] = c;
        }
        return t;
    }();
    quint32 c = 0xFFFFFFFFu;
    for (int i = 0; i < d.size(); i++)
        c = tbl[(c ^ (quint8)d[i]) & 0xFF] ^ (c >> 8); /* NOLINT */
    return c ^ 0xFFFFFFFFu;
}

/* 2026-12-03（B8-04）：块文件原子写，crc.bin/blocks.bin 定点写；任一失败返回 false，
 * 调用方降级 RAM-only，不再虚增 m_diskBytes。 */
bool BlockCacheStore::blockToDisk(Shared &st, int idx, const QByteArray &data)
{
    const QString bp = st.dir + QString("/b%1.bin").arg(idx);
    QSaveFile bf(bp);
    if (!bf.open(QIODevice::WriteOnly)) return false;
    if (bf.write(data) != data.size())
    {
        bf.cancelWriting();
        return false;
    }
    if (!bf.commit()) return false;

    bool crcOk = false;
    QFile cf(st.dir + "/crc.bin");
    if (cf.open(QIODevice::ReadWrite))
    {
        const qint64 need = (qint64)st.blockCount * 4;
        if (cf.size() >= need || cf.resize(need))
        {
            const quint32 v = crc32Of(data);
            const char cs[4] = {(char)(v & 0xFF), (char)((v >> 8) & 0xFF),
                                (char)((v >> 16) & 0xFF), (char)((v >> 24) & 0xFF)};
            if (cf.seek((qint64)idx * 4) && cf.write(cs, 4) == 4) crcOk = true;
        }
    }
    if (!crcOk)
    {
        QFile::remove(bp);
        return false;
    }
    bool blkOk = false;
    QFile bits(st.dir + "/blocks.bin");
    if (bits.open(QIODevice::ReadWrite))
    {
        if (bits.size() >= st.blockCount || bits.resize(st.blockCount))
        {
            const char one = 1;
            if (bits.seek(idx) && bits.write(&one, 1) == 1) blkOk = true;
        }
    }
    if (!blkOk)
    {
        QFile::remove(bp);
        return false;
    }
    return true;
}

void BlockCacheStore::wakeAll(Shared &st) { st.cv.wakeAll(); }

bool BlockCacheStore::ensureBlock(Shared &st, int idx)
{
    if (idx < 0 || idx >= st.blockCount) return false;
    const long long pos = (long long)idx * st.blockSize;
    const int len = (int)qMin<long long>(st.blockSize, st.size - pos);
    if (len <= 0) return false;
    {
        QMutexLocker l(&st.mu);
        if (st.flags[idx]) return true;
        if (st.inflight.contains(idx))
        {
            /* 他人正在取同一块：等它完成（最多 30s），避免重复网络请求 */
            QElapsedTimer t;
            t.start();
            while (!st.flags[idx] && st.inflight.contains(idx) && !st.stop.load() &&
                   t.elapsed() < 30000)
                st.cv.wait(&st.mu, 100);
            if (st.flags[idx]) return true;
            if (st.stop.load()) return false;
        }
        st.inflight.insert(idx);
    }
    QByteArray data = st.fetch ? st.fetch(pos, len) : QByteArray();
    /* 2026-12-03（B8-N01）：短读绝不当完整块——单参 resize 会填未初始化堆并算 CRC 永久落盘 */
    if (data.size() < len)
    {
        QMutexLocker l(&st.mu);
        st.inflight.remove(idx);
        wakeAll(st);
        return false;
    }
    if (data.size() > len) data.truncate(len);
    {
        QMutexLocker l(&st.mu);
        bool disk = false;
        if (diskBytes(st) + len <= kPerBookCap)
        {
            disk = blockToDisk(st, idx, data);
            if (disk) st.diskBytes += len;
        }
        if (!disk) st.ramOnly.insert(idx);
        st.flags[idx] = 1;
        const int capBlocks = (int)(st.memLimit / st.blockSize);
        if (capBlocks > 0)
        {
            while (st.mem.size() > capBlocks && !st.memOrder.isEmpty())
            {
                const int old = st.memOrder.takeFirst();
                if (!st.mem.contains(old)) continue;
                st.mem.remove(old);
                /* B8-N08：RAM-only 块被驱逐后必须清位，否则虚报 fullyCached */
                if (st.ramOnly.remove(old))
                {
                    st.flags[old] = 0;
                    st.fullyCached.store(false);
                }
            }
        }
        st.memOrder.removeOne(idx);
        st.mem.insert(idx, data);
        st.memOrder.append(idx);
        int have = 0;
        for (int i = 0; i < st.blockCount; i++) have += st.flags[i] ? 1 : 0;
        st.fullyCached.store(have == st.blockCount);
        st.inflight.remove(idx);
        wakeAll(st);
    }
    return true;
}

QByteArray BlockCacheStore::blockData(Shared &st, int idx)
{
    /* 须持 st.mu 调用；内存没有则落盘读 */
    if (idx < 0 || idx >= st.blockCount || !st.flags[idx]) return QByteArray();
    const QByteArray mem = st.mem.value(idx);
    if (!mem.isEmpty()) return mem;
    const QByteArray d = blockFromDisk(st, idx);
    if (d.isEmpty()) return d;
    /* v0.105.0: 读盘 CRC 校验(有 crc.bin 才校验);坏块按缺失返回 -> 重取 */
    QFile cf(st.dir + "/crc.bin");
    if (cf.open(QIODevice::ReadOnly))
    {
        const QByteArray cs = cf.readAll();
        if (cs.size() >= (idx + 1) * 4)
        {
            const quint32 want = (quint8)cs[idx * 4] |
                                 ((quint32)(quint8)cs[idx * 4 + 1] << 8) |
                                 ((quint32)(quint8)cs[idx * 4 + 2] << 16) |
                                 ((quint32)(quint8)cs[idx * 4 + 3] << 24);
            if (crc32Of(d) != want) return QByteArray();
        }
    }
    return d;
}

long long BlockCacheStore::diskBytes(Shared &st)
{
    if (st.diskBytes < 0)
    {
        st.diskBytes = 0;
        const QFileInfoList fs = QDir(st.dir).entryInfoList(QDir::Files);
        for (const QFileInfo &f : fs) st.diskBytes += f.size();
    }
    return st.diskBytes;
}

void BlockCacheStore::warmTail() { m_st->warmTailReq.store(true); }

/* v0.105.0: 顺序缺块合并请求(对齐安卓 COALESCE_BLOCKS=16:一次 Range 拉连续段);
 * v0.111.0: 并发口径——先认领(跳过已有/在途)再取网,落盘后注销在途,多线程不重复取 */
bool BlockCacheStore::fetchSpan(Shared &st, int start, int count)
{
    if (start < 0 || count <= 0 || start >= st.blockCount) return false;
    if (count > st.blockCount - start) count = st.blockCount - start;
    int n = 0;
    {
        QMutexLocker l(&st.mu);
        for (int k = 0; k < count; k++)
        {
            const int idx = start + k;
            if (st.flags[idx] || st.ramOnly.contains(idx) || st.inflight.contains(idx)) break;
            n++;
        }
        if (n == 0) return true;
        for (int k = 0; k < n; k++) st.inflight.insert(start + k);
    } /* 认领后解锁再做网络 IO(与 ensureBlock 同口径,前台读不被阻塞) */
    return fetchSpanClaimed(st, start, n);
}

/* 取已认领段 [start,start+n)：取网→逐块落盘/入内存→注销在途。失败也注销。
 * 2026-12-03（B8-N01）：只落"完整覆盖"的块；短读未覆盖块绝不写盘/置位。 */
bool BlockCacheStore::fetchSpanClaimed(Shared &st, int start, int n)
{
    if (n <= 0 || start < 0 || start >= st.blockCount) return false;
    if (n > st.blockCount - start) n = st.blockCount - start;
    const long long pos = (long long)start * st.blockSize;
    const long long maxLen = qMin<long long>((long long)n * st.blockSize, st.size - pos);
    if (maxLen <= 0)
    {
        QMutexLocker l(&st.mu);
        for (int k = 0; k < n; k++) st.inflight.remove(start + k);
        wakeAll(st);
        return false;
    }
    const int want = (int)maxLen;
    QByteArray data = st.fetch ? st.fetch(pos, want) : QByteArray();
    if (data.isEmpty())
    {
        QMutexLocker l(&st.mu);
        for (int k = 0; k < n; k++) st.inflight.remove(start + k);
        wakeAll(st);
        return false;
    }
    if (data.size() > want) data.truncate(want);
    int stored = 0;
    {
        QMutexLocker l(&st.mu);
        const int got = data.size();
        const int capBlocks = (int)(st.memLimit / st.blockSize);
        for (int k = 0; k < n; k++)
        {
            const int idx = start + k;
            const int off = k * st.blockSize;
            if (off >= got) break;
            const int expLen = (int)qMin<long long>(st.blockSize, st.size - (long long)idx * st.blockSize);
            if (got - off < expLen) break; /* 该块不完整：不写盘、不置位 */
            const QByteArray slice = data.mid(off, expLen);
            bool disk = false;
            if (diskBytes(st) + expLen <= kPerBookCap)
            {
                disk = blockToDisk(st, idx, slice);
                if (disk) st.diskBytes += expLen;
            }
            if (!disk) st.ramOnly.insert(idx);
            st.flags[idx] = 1;
            if (capBlocks > 0)
            {
                while (st.mem.size() > capBlocks && !st.memOrder.isEmpty())
                {
                    const int old = st.memOrder.takeFirst();
                    if (!st.mem.contains(old)) continue;
                    st.mem.remove(old);
                    if (st.ramOnly.remove(old))
                    {
                        st.flags[old] = 0;
                        st.fullyCached.store(false);
                    }
                }
            }
            st.memOrder.removeOne(idx);
            st.mem.insert(idx, slice);
            st.memOrder.append(idx);
            stored++;
        }
        for (int k = 0; k < n; k++) st.inflight.remove(start + k);
        int have = 0;
        for (int i = 0; i < st.blockCount; i++) have += st.flags[i] ? 1 : 0;
        st.fullyCached.store(have == st.blockCount);
        wakeAll(st);
    }
    return stored > 0;
}

int BlockCacheStore::readAt(long long pos, unsigned char *buf, int len)
{
    Shared &st = *m_st;
    if (pos < 0 || len <= 0 || pos >= st.size) return pos >= st.size && len >= 0 ? 0 : -1;
    int done = 0;
    while (done < len)
    {
        const int idx = blockAt(st, pos + done);
        if (idx >= st.blockCount) break;
        if (!ensureBlock(st, idx)) break; /* 取块失败：以短读返回 */
        const int off = (int)(pos + done - (long long)idx * st.blockSize);
        QByteArray blk;
        {
            QMutexLocker l(&st.mu); /* worker 预取并发动 hash：拷出再读 */
            blk = blockData(st, idx);
            if (blk.isEmpty())
            {
                /* v0.105.0: RAM-only 被逐/CRC 坏块——标缺失重取一次 */
                st.flags[idx] = 0;
                st.ramOnly.remove(idx);
                st.fullyCached.store(false);
            }
        }
        if (blk.isEmpty())
        {
            if (!ensureBlock(st, idx)) break;
            QMutexLocker l(&st.mu);
            blk = blockData(st, idx);
            if (blk.isEmpty()) break;
        }
        const int n = qMin(len - done, blk.size() - off);
        if (n <= 0) break;
        memcpy(buf + done, blk.constData() + off, n);
        done += n;
        if ((long long)idx * st.blockSize + off + n >= st.size) break; /* 尾 */
    }
    /* 阅读位置窗口预取提示 */
    if (done > 0) setWindow(pos);
    return done;
}

void BlockCacheStore::setWindow(long long pos)
{
    m_st->windowAt.store((long long)blockAt(*m_st, pos));
}

void BlockCacheStore::startWorker()
{
    if (!m_workers.isEmpty()) return;
    for (int i = 0; i < m_st->fillThreads; i++)
    {
        Worker *w = new Worker(m_st);
        m_workers.append(w);
        w->start();
    }
}

/* 2026-12-03（B8-03）：停止时只置取消并等待；超时线程脱管（finished→deleteLater），
 * Shared 由线程自持，绝不 delete 运行中的 QThread，也不释放其仍在使用的状态。 */
void BlockCacheStore::stopWorker()
{
    if (!m_st) return;
    m_st->stop.store(true);
    m_st->hold.store(false);
    {
        QMutexLocker l(&m_st->mu);
        wakeAll(*m_st);
    }
    bool stuck = false;
    for (QThread *w : m_workers)
    {
        if (w->wait(1500))
            delete w;
        else
        {
            stuck = true;
            w->setParent(nullptr);
            QObject::connect(w, &QThread::finished, w, &QObject::deleteLater);
        }
    }
    m_workers.clear();
    if (stuck) evt("bcs_stop_stuck", QString::number(m_st->fillThreads));
}

/* v0.111.0：开引擎前预取头/尾段——同步串行两次合并请求（无残留线程，栈上
 * smoke 会话也安全；并行收益交给后台多线程补齐）。预取期后台已由 ctor 置 hold。 */
void BlockCacheStore::prefillEnds(int headBlocks, int tailBlocks, int deadlineMs)
{
    Shared &st = *m_st;
    headBlocks = qBound(0, headBlocks, st.blockCount);
    tailBlocks = qBound(0, tailBlocks, st.blockCount);
    const qint64 t0 = QDateTime::currentMSecsSinceEpoch();
    int hn = 0, tn = 0, ts = st.blockCount;
    {
        /* 先认领着/尾缺块（后台暂停中，不被抢走） */
        QMutexLocker l(&st.mu);
        for (int k = 0; k < headBlocks; k++)
        {
            if (st.flags[k] || st.ramOnly.contains(k) || st.inflight.contains(k)) break;
            st.inflight.insert(k);
            hn++;
        }
        /* 尾段取"连续缺块后缀"（xref/中央目录在最末） */
        for (int idx = st.blockCount - 1; idx >= 0 && idx >= st.blockCount - tailBlocks; idx--)
        {
            if (st.flags[idx] || st.ramOnly.contains(idx) || st.inflight.contains(idx)) break;
            ts = idx;
            tn++;
        }
        for (int k = 0; k < tn; k++) st.inflight.insert(ts + k);
    }
    st.hold.store(false); /* 放行后台补齐 */
    QElapsedTimer timer;
    timer.start();
    if (hn > 0) fetchSpanClaimed(st, 0, hn);
    if (tn > 0)
    {
        if (timer.elapsed() > deadlineMs)
        {
            QMutexLocker l(&st.mu);
            for (int k = 0; k < tn; k++) st.inflight.remove(ts + k);
            wakeAll(st);
        }
        else
            fetchSpanClaimed(st, ts, tn);
    }
    evt("rc_prefill", QString("head=%1 tail=%2 ms=%3")
            .arg(hn).arg(tn)
            .arg(QDateTime::currentMSecsSinceEpoch() - t0));
}

void BlockCacheStore::workerMain(const std::shared_ptr<Shared> &sp)
{
    Shared &st = *sp;
    /* P2 位置窗口优先 + P3 整书补齐；缺块失败置 bgDead 退出（前台读不受影响） */
    while (!st.stop.load())
    {
        if (st.hold.load())
        {
            /* v0.111.0：预取期暂停补齐（头/尾段让给 prefillEnds）；10s 兜底自解 */
            if (QDateTime::currentMSecsSinceEpoch() - st.holdAt.load() > 10000)
                st.hold.store(false);
            else
            {
                QThread::msleep(40);
                continue;
            }
        }
        if (st.bgDead.load() || !st.fillWhole.load())
        {
            QThread::msleep(120);
            continue;
        }
        if (st.warmTailReq.exchange(false))
        {
            if (st.blockSize <= 64 * 1024 && st.blockCount >= 2)
                fetchSpan(st, st.blockCount - 2, 2); /* v0.105.0: 尾 2 块预热(PDF xref/trailer) */
            continue;
        }
        int target = -1;
        {
            /* v0.111.0：多线程补齐——扫描持锁并跳过在途块（并发认领不重复取） */
            QMutexLocker l(&st.mu);
            const long long w = st.windowAt.load();
            if (w >= 0)
            {
                for (int d = 0; d <= qMax(st.depthFwd, st.depthBack); d++)
                {
                    const int a = (int)w + d, b = (int)w - d;
                    if (a < st.blockCount && !st.flags[a] && !st.inflight.contains(a))
                    {
                        target = a;
                        break;
                    }
                    if (b >= 0 && b <= a && d <= st.depthBack && !st.flags[b] &&
                        !st.inflight.contains(b))
                    {
                        target = b;
                        break;
                    }
                }
            }
            if (target < 0)
            {
                for (int i = 0; i < st.blockCount; i++)
                    if (!st.flags[i] && !st.inflight.contains(i))
                    {
                        target = i;
                        break;
                    }
            }
        }
        if (target < 0)
        {
            QThread::msleep(200);
            continue;
        }
        /* v0.105.0: 合并请求优先(<=16 块一次 Range),失败回落单块 */
        bool ok = fetchSpan(st, target, 16);
        if (!ok) ok = ensureBlock(st, target);
        if (!ok) st.bgDead.store(true); /* 网络故障：停止后台（会话重开复位） */
    }
}

void BlockCacheStore::enforceCap(long long maxMB, const QString &cacheRoot,
                                 const QString &keepDir)
{
    if (maxMB <= 0) return;
    QDir root(cacheRoot + "/remote-blocks");
    if (!root.exists()) return;
    qint64 total = 0;
    QHash<QString, qint64> dirBytes;
    const QFileInfoList dirs = root.entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot |
                                                  QDir::NoSymLinks);
    for (const QFileInfo &d : dirs)
    {
        qint64 s = 0;
        const QFileInfoList fs = QDir(d.absoluteFilePath()).entryInfoList(QDir::Files);
        for (const QFileInfo &f : fs) s += f.size();
        dirBytes.insert(d.absoluteFilePath(), s);
        total += s;
    }
    if (total <= maxMB * 1024 * 1024) return;
    QList<QPair<qint64, QString>> byMtime;
    for (const QFileInfo &d : dirs)
        byMtime.append(qMakePair(d.lastModified().toMSecsSinceEpoch(), d.absoluteFilePath()));
    std::sort(byMtime.begin(), byMtime.end());
    for (const auto &p : byMtime)
    {
        if (total <= maxMB * 1024 * 1024) break;
        if (!keepDir.isEmpty() && p.second == keepDir) continue; /* P0：在读书保护 */
        const qint64 s = dirBytes.value(p.second);
        QDir(p.second).removeRecursively();
        total -= s;
    }
}

/* v1.9.0（P1-6）：已缓存字节（blocks.bin 位图口径，锁内统计） */
long long BlockCacheStore::cachedBytes() const
{
    const Shared &st = *m_st;
    long long have = 0;
    {
        QMutexLocker l(&st.mu);
        for (int i = 0; i < st.blockCount; i++)
            if (st.flags[i]) have += st.blockSize;
    }
    return qMin(have, st.size);
}

/* P0 适配：窗口深度按偏好接线（前/后 % × 窗口字节 / 块长，1..128 块） */
void BlockCacheStore::setDepths(int fwdBlocks, int backBlocks)
{
    QMutexLocker l(&m_st->mu);
    m_st->depthFwd = qBound(1, fwdBlocks, 128);
    m_st->depthBack = qBound(1, backBlocks, 128);
}

} // namespace hr
