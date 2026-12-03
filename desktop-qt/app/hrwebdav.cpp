#include "hrwebdav.h"
#include "hrpaths.h"

#include <QCryptographicHash>
#include <QDateTime>
#include <QEventLoop>
#include <QHash>
#include <QLocale>
#include <QMutexLocker>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QRandomGenerator>
#include <QRegularExpression>
#include <QStringList>
#include <QThreadStorage>
#include <QTimer>
#include <QUrl>
#include <QXmlStreamReader>

namespace hr
{

/* ---- HTTP Digest（RFC 2617 qop=auth；v1.1.0 移自 hropds 供两通道共用） ---- */

/* 2026-12-03（B8-N05）：引号感知状态机解析认证参数——realm/qop 内含逗号时
 * 旧 split(',') 会把值切碎，qop="auth,auth-int" 永远匹配不到 auth。 */
static QHash<QString, QString> parseAuthParams(const QString &body)
{
    QHash<QString, QString> ch;
    int i = 0;
    const int n = body.size();
    while (i < n)
    {
        while (i < n && (body[i] == ',' || body[i].isSpace())) i++;
        if (i >= n) break;
        int ks = i;
        while (i < n && body[i] != '=' && body[i] != ',') i++;
        const QString k = body.mid(ks, i - ks).trimmed().toLower();
        if (i < n && body[i] == '=')
        {
            i++;
            while (i < n && body[i].isSpace()) i++;
            QString v;
            if (i < n && body[i] == '"')
            {
                i++;
                while (i < n && body[i] != '"')
                {
                    if (body[i] == '\\' && i + 1 < n) i++;
                    v += body[i++];
                }
                if (i < n) i++;
            }
            else
            {
                const int vs = i;
                while (i < n && body[i] != ',') i++;
                v = body.mid(vs, i - vs).trimmed();
            }
            if (!k.isEmpty()) ch.insert(k, v);
        }
        while (i < n && body[i] != ',') i++;
        if (i < n) i++;
    }
    return ch;
}

/* 从可能含多方案的 WWW-Authenticate 中取出指定 scheme 的挑战段（大小写不敏感） */
static QString pickChallenge(const QString &header, const char *scheme)
{
    const QString h = header.trimmed();
    const int idx = h.indexOf(QString::fromLatin1(scheme), 0, Qt::CaseInsensitive);
    if (idx < 0) return QString();
    const QString sub = h.mid(idx);
    /* 截到下一个方案之前（逗号后的 "Digest/Basic/Negotiate ..."）——两方案间以
     * ", Basic" 形式出现；参数之间的逗号后面是 key=，不会误判。 */
    static const QRegularExpression nextScheme(
        QString::fromLatin1(",\\s*(Basic|Digest|NTLM|Negotiate|Bearer)\\s"),
        QRegularExpression::CaseInsensitiveOption);
    const QRegularExpressionMatch m = nextScheme.match(sub, 1);
    return m.hasMatch() ? sub.left(m.capturedStart()) : sub;
}

static QString davDigestAuthNc(const QString &method, const QString &uri, const QString &user,
                               const QString &pass, const QString &challenge, int nc)
{
    const QHash<QString, QString> ch = parseAuthParams(challenge);
    const QString realm = ch.value("realm"), nonce = ch.value("nonce");
    if (realm.isEmpty() || nonce.isEmpty()) return QString();
    if (!ch.value("algorithm", "MD5").toUpper().contains("MD5")) return QString();
    QString qop;
    const QStringList qs = ch.value("qop").split(',');
    for (const QString &x : qs)
        if (x.trimmed() == "auth") qop = "auth";
    const auto md5 = [](const QString &s) {
        return QString::fromLatin1(
            QCryptographicHash::hash(s.toUtf8(), QCryptographicHash::Md5).toHex());
    };
    const QString ha1 = md5(user + ":" + realm + ":" + pass);
    const QString ha2 = md5(method + ":" + uri);
    /* B8-02：cnonce 用系统强随机，不再 md5(nonce+时间) 弱熵 */
    const QString cnonce =
        QString::number(QRandomGenerator::system()->generate64(), 16).left(16);
    const QString ncStr = QString("%1").arg(nc > 0 ? nc : 1, 8, 10, QLatin1Char('0'));
    const QString resp = qop.isEmpty()
                             ? md5(ha1 + ":" + nonce + ":" + ha2)
                             : md5(ha1 + ":" + nonce + ":" + ncStr + ":" + cnonce + ":" + qop +
                                   ":" + ha2);
    QString out = QString("Digest username=\"%1\", realm=\"%2\", nonce=\"%3\", uri=\"%4\", "
                          "response=\"%5\"")
                      .arg(user, realm, nonce, uri, resp);
    if (ch.contains("opaque")) out += QString(", opaque=\"%1\"").arg(ch.value("opaque"));
    if (!qop.isEmpty())
        out += QString(", qop=auth, nc=%1, cnonce=\"%2\", algorithm=MD5").arg(ncStr, cnonce);
    return out;
}

QString davDigestAuth(const QString &method, const QString &uri, const QString &user,
                      const QString &pass, const QString &challenge)
{
    return davDigestAuthNc(method, uri, user, pass, challenge, 1);
}

static QString basicAuth(const QString &user, const QString &pass)
{
    return "Basic " + QString::fromLatin1(
                          QByteArray(QString(user + ":" + pass).toUtf8()).toBase64());
}

WebDavClient::WebDavClient(const QString &baseUrl, const QString &user, const QString &pass)
    : m_base(baseUrl.trimmed()), m_user(user), m_pass(pass)
{
    if (!m_base.endsWith('/')) m_base += '/';
}

/* 2026-12-03（B8-N03）：配置页/浏览页传入的是 "/" 之类的相对路径或裸路径，
 * 统一基于构造时的 base 解析为绝对 URL（幂等；已是绝对 URL 原样返回）。 */
QString WebDavClient::resolveUrl(const QString &urlOrRel) const
{
    const QString s = urlOrRel.trimmed();
    const QUrl u(s);
    if (!u.scheme().isEmpty()) return s;
    QString b = m_base;
    if (!b.endsWith('/')) b += '/';
    QString r = s;
    while (r.startsWith('/')) r.remove(0, 1);
    return r.isEmpty() ? b : b + r;
}

int WebDavClient::perform(const char *verb, const QString &url, const QByteArray &body,
                          const QString &contentType,
                          const QVector<QPair<QByteArray, QByteArray>> &extra,
                          QByteArray *outBody, QHash<QByteArray, QByteArray> *outHeaders)
{
    /* QNAM 有线程亲和：取块会从工作线程发起——每线程独立实例（QThreadStorage 线程退出自清） */
    static QThreadStorage<QNetworkAccessManager *> g_nam;
    if (!g_nam.hasLocalData()) g_nam.setLocalData(new QNetworkAccessManager());
    QNetworkAccessManager *nam = g_nam.localData();
    const QString abs = resolveUrl(url);
    QUrl u(abs);
    if (!u.isValid() || u.scheme().isEmpty()) return 0;
    const QString uri = u.path(QUrl::FullyEncoded) +
                        (u.hasQuery() ? "?" + u.query(QUrl::FullyEncoded) : QString());
    const bool https = u.scheme().compare(QString::fromLatin1("https"),
                                          Qt::CaseInsensitive) == 0;

    int mode = 0, nc = 0;
    QString cachedChal;
    {
        QMutexLocker l(&m_authMu);
        mode = m_authMode;
        cachedChal = m_digestChal;
        if (mode == 2) nc = ++m_nc;
    }
    QByteArray pre;
    if (!m_user.isEmpty())
    {
        if (mode == 2 && !cachedChal.isEmpty())
        {
            const QString da = davDigestAuthNc(verb, uri, m_user, m_pass, cachedChal, nc);
            if (!da.isEmpty()) pre = da.toLatin1();
        }
        else if (mode == 1 || (mode == 0 && https))
            pre = basicAuth(m_user, m_pass).toLatin1(); /* 仅 HTTPS 首包预置 Basic（B8-02） */
    }

    auto send = [&](const QByteArray &authHdr) -> QNetworkReply *
    {
        QNetworkRequest req(u);
        /* 同源重定向：既避免 Qt5/Qt6 默认策略分叉，也防 Authorization 被带去跨站 */
        req.setAttribute(QNetworkRequest::RedirectPolicyAttribute,
                         QNetworkRequest::SameOriginRedirectPolicy);
        if (!authHdr.isEmpty()) req.setRawHeader("Authorization", authHdr);
        /* 2026-12-03（B8-N06 实证）：mod_deflate 会把 .txt 压成 gzip 且 HEAD 不再给
         * Content-Length、Range 也按压缩表示切片。字节级读取必须要求 identity。 */
        req.setRawHeader("Accept-Encoding", "identity");
        for (const auto &h : extra) req.setRawHeader(h.first, h.second);
        if (!contentType.isEmpty())
            req.setHeader(QNetworkRequest::ContentTypeHeader, contentType);
        QNetworkReply *rep = nullptr;
        if (strcmp(verb, "GET") == 0) rep = nam->get(req);
        else if (strcmp(verb, "PUT") == 0) rep = nam->put(req, body);
        else if (strcmp(verb, "PROPFIND") == 0)
            rep = nam->sendCustomRequest(req, "PROPFIND", body);
        else if (strcmp(verb, "MKCOL") == 0) rep = nam->sendCustomRequest(req, "MKCOL");
        else if (strcmp(verb, "HEAD") == 0) rep = nam->head(req);
        else if (strcmp(verb, "DELETE") == 0) rep = nam->sendCustomRequest(req, "DELETE");
        else rep = nam->sendCustomRequest(req, verb, body);
        /* 2026-12-03（B8-N05）：30s 超时，服务端挂起不再永久卡死调用线程 */
        auto *tm = new QTimer(rep);
        tm->setSingleShot(true);
        QObject::connect(tm, &QTimer::timeout, rep, &QNetworkReply::abort);
        tm->start(30000);
        QEventLoop loop;
        QObject::connect(rep, &QNetworkReply::finished, &loop, &QEventLoop::quit);
        loop.exec(QEventLoop::ExcludeUserInputEvents); /* 主线程调用时禁止重入关对话框 */
        return rep;
    };

    QNetworkReply *rep = send(pre);
    int code = rep->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    if (code == 401 && !m_user.isEmpty())
    {
        const QString chalHdr = QString::fromUtf8(rep->rawHeader("WWW-Authenticate"));
        const QString dch = pickChallenge(chalHdr, "Digest");
        if (!dch.isEmpty())
        {
            {
                QMutexLocker l(&m_authMu);
                m_authMode = 2;
                m_digestChal = dch;
                nc = ++m_nc;
            }
            const QString da = davDigestAuthNc(verb, uri, m_user, m_pass, dch, nc);
            if (!da.isEmpty())
            {
                rep->deleteLater();
                rep = send(da.toLatin1());
                code = rep->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
            }
        }
        else if (mode != 1 &&
                 chalHdr.contains(QString::fromLatin1("Basic"), Qt::CaseInsensitive))
        {
            /* 服务端只接受 Basic：此时才发（http 下首包未被预置，符合 B8-02） */
            {
                QMutexLocker l(&m_authMu);
                m_authMode = 1;
            }
            rep->deleteLater();
            rep = send(basicAuth(m_user, m_pass).toLatin1());
            code = rep->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        }
    }
    if (outHeaders)
    {
        for (const QByteArray &h : rep->rawHeaderList())
        {
            outHeaders->insert(h.toLower(), rep->rawHeader(h));
        }
    }
    const bool httpOk = code >= 200 && code < 300;
    if (outBody)
    {
        const QByteArray b = rep->readAll();
        /* 非 2xx 的正文可能是错误页（404 HTML），不交给调用方当书/配置落盘 */
        *outBody = httpOk ? b : QByteArray();
    }
    rep->deleteLater();
    return code;
}

int WebDavClient::request(const char *verb, const QString &url, const QByteArray &body,
                          const QString &contentType, QByteArray *outBody, const char *depth)
{
    QVector<QPair<QByteArray, QByteArray>> extra;
    if (depth) extra.append(qMakePair(QByteArray("Depth"), QByteArray(depth)));
    return perform(verb, url, body, contentType, extra, outBody);
}

bool WebDavClient::list(const QString &dirUrl, QVector<DavEntry> *out, QString *err)
{
    out->clear();
    const QByteArray propfind =
        "<?xml version=\"1.0\"?>\r\n"
        "<a:propfind xmlns:a=\"DAV:\"><a:prop>"
        "<a:displayname/><a:resourcetype/><a:getcontentlength/><a:getlastmodified/>"
        "</a:prop></a:propfind>";
    QString url = resolveUrl(dirUrl);
    /* 集合 PROPFIND 必须带尾斜杠：apache 对无斜杠集合返回 301，而 QNAM 不为自定义动词跟随重定向 */
    if (!url.endsWith('/')) url += '/';
    QByteArray body;
    const int code = request("PROPFIND", url, propfind, "application/xml", &body, "1");
    if (code != 207)
    {
        if (err) *err = QString("PROPFIND %1").arg(code);
        return false;
    }
    const QUrl base(url);
    QString reqPath = base.path(QUrl::FullyDecoded);
    if (!reqPath.endsWith('/')) reqPath += '/';
    if (reqPath.isEmpty()) reqPath = QLatin1String("/");

    /* 2026-12-03（B8-N06）：QXmlStreamReader 解析——命名空间无关、自动反解 XML 实体、
     * 逐 response 校验 status，并解析 getlastmodified；路径按编码串解析后再解码，
     * 含 #/? 的文件名不再被截断。 */
    QXmlStreamReader xr(body);
    QString href;
    bool isDir = false;
    long long size = 0, mtime = 0;
    bool inResp = false, inPropstat = false;
    int directStatus = 0;
    int appended = 0;
    auto flush = [&]()
    {
        if (href.isEmpty()) return;
        if (directStatus != 0 && (directStatus < 200 || directStatus >= 300)) return;
        const QUrl hu = [&]() {
            QUrl t = QUrl::fromEncoded(href.toUtf8());
            if (t.isRelative()) t = base.resolved(t);
            return t;
        }();
        const QString p = hu.path(QUrl::FullyDecoded);
        if (p.isEmpty()) return;
        const QString withSlash = p.endsWith('/') ? p : p + QLatin1Char('/');
        if (p == reqPath || withSlash == reqPath) return; /* 自身 */
        DavEntry e;
        e.name = p.endsWith('/') ? p.section('/', -2, -2) : p.section('/', -1, -1);
        if (e.name.isEmpty()) return;
        e.isDir = isDir;
        e.size = size;
        e.mtime = mtime;
        out->append(e);
        appended++;
    };
    while (!xr.atEnd())
    {
        xr.readNext();
        if (xr.isStartElement())
        {
            const QString ln = xr.name().toString().toLower();
            if (ln == QLatin1String("response"))
            {
                inResp = true;
                inPropstat = false;
                directStatus = 0;
                href.clear();
                isDir = false;
                size = 0;
                mtime = 0;
            }
            else if (inResp && ln == QLatin1String("propstat"))
                inPropstat = true;
            else if (inResp && ln == QLatin1String("href"))
                href = xr.readElementText().trimmed();
            else if (inResp && ln == QLatin1String("collection"))
                isDir = true;
            else if (inResp && ln == QLatin1String("getcontentlength"))
                size = xr.readElementText().trimmed().toLongLong();
            else if (inResp && ln == QLatin1String("getlastmodified"))
            {
                const QString txt = xr.readElementText().trimmed();
                QDateTime dt = QDateTime::fromString(txt, Qt::RFC2822Date);
                if (!dt.isValid())
                    dt = QLocale::c().toDateTime(txt, QString::fromLatin1("ddd, dd MMM yyyy HH:mm:ss 'GMT'"));
                if (dt.isValid()) mtime = dt.toMSecsSinceEpoch();
            }
            else if (inResp && ln == QLatin1String("status"))
            {
                const QString st = xr.readElementText();
                const QRegularExpressionMatch m =
                    QRegularExpression(QString::fromLatin1("\\b(\\d{3})\\b")).match(st);
                if (m.hasMatch())
                {
                    /* propstat 内 404 只代表个别属性缺失，不影响资源本身 */
                    if (!inPropstat) directStatus = m.captured(1).toInt();
                }
            }
        }
        else if (xr.isEndElement() && inResp)
        {
            const QString ln = xr.name().toString().toLower();
            if (ln == QLatin1String("propstat"))
                inPropstat = false;
            else if (ln == QLatin1String("response"))
            {
                flush();
                inResp = false;
            }
        }
    }
    if (xr.hasError())
    {
        if (err) *err = QString("PROPFIND XML: %1").arg(xr.errorString());
        return appended > 0; /* 已解析出的条目仍可用 */
    }
    return true;
}

QByteArray WebDavClient::get(const QString &url, int *code)
{
    QByteArray body;
    const int c = request("GET", url, QByteArray(), QString(), &body, nullptr);
    if (code) *code = c;
    return body;
}

QByteArray WebDavClient::getRange(const QString &url, long long start, int len, int *code)
{
    if (start < 0 || len <= 0)
    {
        if (code) *code = 0;
        return QByteArray();
    }
    QVector<QPair<QByteArray, QByteArray>> extra;
    extra.append(qMakePair(
        QByteArray("Range"),
        QString("bytes=%1-%2").arg(start).arg(start + len - 1).toLatin1()));
    QByteArray body;
    const int c = perform("GET", url, QByteArray(), QString(), extra, &body);
    if (code) *code = c;
    if (c == 206) return body;
    /* 忽略 Range 返回 200：从整文切片（服务端合法降级，不再直接判失败） */
    if (c == 200 && body.size() >= start + len) return body.mid((int)start, len);
    if (c == 200 && body.size() > start) return body.mid((int)start);
    return QByteArray();
}

long long WebDavClient::contentLength(const QString &url)
{
    QHash<QByteArray, QByteArray> hs;
    QByteArray body;
    const int c = perform("HEAD", url, QByteArray(), QString(), {}, &body, &hs);
    bool ok = false;
    const long long len = hs.value(QByteArray("content-length")).toLongLong(&ok);
    if (c != 200 && c != 206)
        evt("dav_head_fail", QString("code=%1 url=%2").arg(c).arg(url.left(80)));
    /* 契约：只有确定长度才返回 >=0；缺头/小写兼容失败一律 -1（B8-N06） */
    return ((c == 200 || c == 206) && ok && len >= 0) ? len : -1;
}

bool WebDavClient::put(const QString &url, const QByteArray &data, const QString &contentType)
{
    const int c = request("PUT", url, data, contentType, nullptr, nullptr);
    return c >= 200 && c < 300;
}

bool WebDavClient::mkcol(const QString &url)
{
    const int c = request("MKCOL", url, QByteArray(), QString(), nullptr, nullptr);
    return c == 201 || c == 405; /* 405=已存在 */
}

bool WebDavClient::exists(const QString &url)
{
    const int c = request("HEAD", url, QByteArray(), QString(), nullptr, nullptr);
    return c >= 200 && c < 300;
}

bool WebDavClient::del(const QString &url)
{
    const int c = perform("DELETE", url, QByteArray(), QString(), {}, nullptr);
    return (c >= 200 && c < 300) || c == 404; /* 404=服务器上已无此件 */
}

} // namespace hr

