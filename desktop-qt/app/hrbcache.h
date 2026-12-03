/* 远程书块缓存（对齐 core/remote/BlockCacheStore.kt：LRU 内存 + 磁盘块 + P2 位置窗口预取 + P3 整书补齐）。 */
#ifndef HRBCACHE_H
#define HRBCACHE_H

#include <QByteArray>
#include <QHash>
#include <QList>
#include <QMutex>
#include <QSet>
#include <QString>
#include <functional>
#include <memory>

class QThread;

namespace hr
{

class BlockCacheStore
{
public:
    typedef std::function<QByteArray(long long pos, int len)> Fetcher;

    /* key=内容指纹；目录 cache/remote-blocks/<key>/（尺寸/块长变化自动重建） */
    BlockCacheStore(const QString &key, long long size, int blockSize, Fetcher fetcher,
                    long long memLimitBytes, int fillThreads = 1);
    ~BlockCacheStore();

    /* P1 前台读：缺块当场取（锁外网络），返回实读字节数；-1=错误 */
    int readAt(long long pos, unsigned char *buf, int len);

    long long totalSize() const;
    bool fullyCached() const;
    void setFillWhole(bool on);
    /* P0 适配 2026-11-04：上限接线需要目录保护 + 晋升/窗口读取 */
    QString dirPath() const;
    int blockSizeFor() const;
    void setDepths(int fwdBlocks, int backBlocks); /* 前后窗口深度（块数） */
    void warmTail(); /* v0.105.0: 页式格式尾块预热(PDF xref/trailer 在尾部) */

    /* P2/P3 后台多工作线程（v0.111.0：并行 span 补齐；webdav/opds 每线程独立连接真并发） */
    void startWorker();
    /* v0.111.0：开引擎前预取头/尾块（两次合并请求，同步串行；预取期后台补齐暂停）；
     * 引擎 open 的格式头与容器索引读（PDF xref/EPUB 中央目录）全命中 */
    void prefillEnds(int headBlocks, int tailBlocks, int deadlineMs = 8000);
    void stopWorker();
    void setWindow(long long pos); /* 阅读位置变化时调 */

    static void enforceCap(long long maxMB, const QString &cacheRoot,
                           const QString &keepDir = QString()); /* keepDir=在读书保护 */
    /* v1.9.0（P1-6）：已缓存字节（blocks.bin 位图口径，锁内统计；UI 进度显示） */
    long long cachedBytes() const;

private:
    /* v1.2026.12（B8-03/B8-10）：全部可变状态集中到 Shared，由 shared_ptr 托管。
     * Worker 线程只持有 Shared，不再持 BlockCacheStore*——宿主析构后线程可安全跑完，
     * 既避免 UAF，也避免 Qt6 "Destroyed while thread is still running" qFatal。 */
    struct Shared;
    class Worker;
    friend class Worker;

    static void workerMain(const std::shared_ptr<Shared> &st);
    static bool ensureBlock(Shared &st, int idx);
    static bool fetchSpan(Shared &st, int start, int count);
    static bool fetchSpanClaimed(Shared &st, int start, int n);
    static QByteArray blockData(Shared &st, int idx);
    static QByteArray blockFromDisk(const Shared &st, int idx);
    static bool blockToDisk(Shared &st, int idx, const QByteArray &data);
    static long long diskBytes(Shared &st);
    static int blockAt(const Shared &st, long long pos);
    static void wakeAll(Shared &st);

    std::shared_ptr<Shared> m_st;
    QVector<QThread *> m_workers;
};

/* v1.9.0（P1-6/P1-7）：块缓存会话 UI 侧抽象——ReaderWindow 经 dynamic_cast 探测，
 * 不知会话具体类型；BcsHolder（librarywindow）实现转发 */
class CacheProgressSource
{
public:
    virtual ~CacheProgressSource() = default;
    virtual long long cacheCachedBytes() const = 0;
    virtual long long cacheTotalBytes() const = 0;
    virtual void cacheSetWindow(long long pos) = 0;
};

} // namespace hr

#endif /* HRBCACHE_H */
