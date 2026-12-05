# -*- coding: utf-8 -*-
"""OPDS mock server for the HowRead (HarmonyOS) autotest suite.

用法: python tools/opds_mock.py [port] [book_dir]
      port     默认 8791
      book_dir 真实书籍目录（默认 ci/autotest/teskbook），/books/<name> 直接下发

路由:
  GET /opds              入口 Atom feed（1 个子目录 + 2 个 acquisition 条目）
  GET /opds/sub          子目录 feed（1 个 epub 条目）
  GET /opds/auth         需要 Basic 认证的 feed（401 挑战，验证认证对话框）
  GET /books/<name>      从 book_dir 下发真实文件（application/epub+zip 等）
  GET /                  简易索引（自测 curl 用）

应用侧断言面: opds_feed_loaded / opds_download_done / opds_download_fail。
"""
import os
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8791
HERE = os.path.dirname(os.path.abspath(__file__))
BOOK_DIR = sys.argv[2] if len(sys.argv) > 2 else os.path.normpath(
    os.path.join(HERE, '..', '..', 'autotest', 'teskbook'))
AUTH_USER = 'howread'
AUTH_PASS = 'howread123'

ENTRY_XML = """<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom" xmlns:opds="http://opds-spec.org/2010/catalog">
  <id>urn:howread:ci:root</id>
  <title>HowRead CI OPDS</title>
  <updated>2026-12-05T00:00:00Z</updated>
  <entry>
    <title>CI 子目录</title>
    <id>urn:howread:ci:sub</id>
    <updated>2026-12-05T00:00:00Z</updated>
    <link rel="subsection" type="application/atom+xml;profile=opds-catalog"
          href="/opds/sub"/>
  </entry>
  <entry>
    <title>CI-Alice-EPUB</title>
    <id>urn:howread:ci:alice</id>
    <updated>2026-12-05T00:00:00Z</updated>
    <author><name>Lewis Carroll</name></author>
    <category term="测试"/>
    <link rel="http://opds-spec.org/acquisition/open-access"
          type="application/epub+zip" href="/books/alicesadventures.epub"/>
  </entry>
  <entry>
    <title>CI-Demo-TXT</title>
    <id>urn:howread:ci:txt</id>
    <updated>2026-12-05T00:00:00Z</updated>
    <link rel="http://opds-spec.org/acquisition/open-access"
          type="text/plain" href="/books/demo.txt"/>
  </entry>
</feed>
"""

SUB_XML = """<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom" xmlns:opds="http://opds-spec.org/2010/catalog">
  <id>urn:howread:ci:sub</id>
  <title>CI 子目录</title>
  <updated>2026-12-05T00:00:00Z</updated>
  <entry>
    <title>CI-Test-EPUB</title>
    <id>urn:howread:ci:book</id>
    <updated>2026-12-05T00:00:00Z</updated>
    <link rel="http://opds-spec.org/acquisition/open-access"
          type="application/epub+zip" href="/books/test.epub"/>
  </entry>
</feed>
"""

MIME = {
    '.epub': 'application/epub+zip',
    '.pdf': 'application/pdf',
    '.txt': 'text/plain; charset=utf-8',
    '.mobi': 'application/x-mobipocket-ebook',
    '.fb2': 'application/x-fictionbook+xml',
    '.zip': 'application/zip',
    '.cbz': 'application/vnd.comicbook+zip',
}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        sys.stderr.write('[opds_mock] %s\n' % (fmt % args))

    def _xml(self, body):
        data = body.encode('utf-8')
        self.send_response(200)
        self.send_header('Content-Type', 'application/atom+xml; charset=utf-8')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _auth_ok(self):
        hdr = self.headers.get('Authorization', '')
        if not hdr.startswith('Basic '):
            return False
        import base64
        try:
            raw = base64.b64decode(hdr[6:]).decode('utf-8')
        except Exception:
            return False
        return raw == '%s:%s' % (AUTH_USER, AUTH_PASS)

    def _unauthorized(self):
        body = b'<html><body>401</body></html>'
        self.send_response(401)
        self.send_header('WWW-Authenticate', 'Basic realm="HowRead CI OPDS"')
        self.send_header('Content-Type', 'text/html')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = unquote(self.path.split('?')[0])
        if path in ('/opds', '/opds/'):
            self._xml(ENTRY_XML)
            return
        if path in ('/opds/sub', '/opds/sub/'):
            self._xml(SUB_XML)
            return
        if path in ('/opds/auth', '/opds/auth/'):
            if not self._auth_ok():
                self._unauthorized()
                return
            self._xml(SUB_XML)
            return
        if path.startswith('/books/'):
            name = os.path.basename(path)
            full = os.path.join(BOOK_DIR, name)
            if not os.path.isfile(full):
                self.send_error(404)
                return
            ext = os.path.splitext(name)[1].lower()
            size = os.path.getsize(full)
            self.send_response(200)
            self.send_header('Content-Type', MIME.get(ext, 'application/octet-stream'))
            self.send_header('Content-Length', str(size))
            self.end_headers()
            with open(full, 'rb') as f:
                while True:
                    chunk = f.read(64 * 1024)
                    if not chunk:
                        break
                    self.wfile.write(chunk)
            return
        if path in ('/', ''):
            body = b'HowRead CI OPDS mock: /opds /opds/sub /opds/auth /books/<name>\n'
            self.send_response(200)
            self.send_header('Content-Type', 'text/plain')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        self.send_error(404)


def main():
    srv = ThreadingHTTPServer(('0.0.0.0', PORT), Handler)
    sys.stderr.write('[opds_mock] listening on :%d book_dir=%s\n' % (PORT, BOOK_DIR))
    srv.serve_forever()


if __name__ == '__main__':
    main()
