/*
 * serve_native.c — minimal development HTTP server for lattice
 *
 * Provides:
 *   lattice_serve_start(port, root)   — start server in background thread
 *   lattice_serve_broadcast_reload()  — push SSE reload to all clients
 *   lattice_serve_stop()              — shut down server
 *
 * SSE endpoint: GET /__lattice_reload
 * File serving: everything else, from the root directory
 * HTML injection: live-reload <script> injected before the last </body>
 */

#if !defined(_WIN32) && !defined(_XOPEN_SOURCE)
#  define _XOPEN_SOURCE 700
#endif

#include <sys/stat.h>

#ifdef _WIN32
#  define WIN32_LEAN_AND_MEAN
#  define FD_SETSIZE 128
#  include <windows.h>
#  include <winsock2.h>
#  include <ws2tcpip.h>
#  pragma comment(lib, "ws2_32.lib")
   typedef SOCKET sock_t;
   typedef int sock_rw_t;
#  define INVALID_SOCK INVALID_SOCKET
#  define sock_close(s) closesocket(s)
#  define sock_write(s,b,n) send(s, b, (int)(n), 0)
#  define sock_read(s,b,n)  recv(s, b, (int)(n), 0)
#  ifndef S_ISDIR
#    define S_ISDIR(m) (((m) & _S_IFMT) == _S_IFDIR)
#  endif
#  ifndef S_ISREG
#    define S_ISREG(m) (((m) & _S_IFMT) == _S_IFREG)
#  endif
#else
#  include <arpa/inet.h>
#  include <errno.h>
#  include <fcntl.h>
#  include <netinet/in.h>
#  include <poll.h>
#  include <pthread.h>
#  include <signal.h>
#  include <sys/socket.h>
#  include <sys/time.h>
#  include <sys/types.h>
#  include <unistd.h>
#  include <time.h>
   typedef int sock_t;
   typedef ssize_t sock_rw_t;
#  define INVALID_SOCK (-1)
#  define sock_close(s) close(s)
#  ifdef MSG_NOSIGNAL
#    define sock_write(s,b,n) send(s, b, n, MSG_NOSIGNAL)
#  else
#    define sock_write(s,b,n) write(s, b, n)
#  endif
#  define sock_read(s,b,n)  read(s, b, n)
#endif

#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ── constants ─────────────────────────────────────────────────────────────── */

#define MAX_SSE_CLIENTS  64
#define MAX_PENDING      32
#define REQUEST_TIMEOUT_MS 5000
#define REQ_BUF_SIZE     8192
#define PATH_MAX_SIZE    4096
#define CTRL_CMD_STOP    'Q'
#define CTRL_CMD_RELOAD  'R'

static const char RELOAD_SCRIPT[] =
    "<script>new EventSource('/__lattice_reload')"
    ".onmessage=function(){location.reload()}</script>";

static const char SSE_HEADERS[] =
    "HTTP/1.1 200 OK\r\n"
    "Content-Type: text/event-stream\r\n"
    "Cache-Control: no-store\r\n"
    "Connection: keep-alive\r\n"
    "\r\n";

static const char RELOAD_EVENT[] = "data: reload\n\n";

static const char NOT_FOUND[] =
    "HTTP/1.1 404 Not Found\r\n"
    "Content-Type: text/plain\r\n"
    "Content-Length: 9\r\n"
    "Connection: close\r\n"
    "\r\n"
    "Not Found";

static const char BAD_REQUEST[] =
    "HTTP/1.1 400 Bad Request\r\n"
    "Content-Type: text/plain\r\n"
    "Content-Length: 11\r\n"
    "Connection: close\r\n"
    "\r\n"
    "Bad Request";

static const char METHOD_NOT_ALLOWED[] =
    "HTTP/1.1 405 Method Not Allowed\r\n"
    "Allow: GET, HEAD\r\n"
    "Content-Type: text/plain\r\n"
    "Content-Length: 18\r\n"
    "Connection: close\r\n"
    "\r\n"
    "Method Not Allowed";

/* ── global server state ───────────────────────────────────────────────────── */

static sock_t           g_listen_fd  = INVALID_SOCK;
static sock_t           g_sse_fds[MAX_SSE_CLIENTS];
static int              g_sse_count  = 0;
static char             g_root[PATH_MAX_SIZE];

#ifndef _WIN32
static int              g_running    = 0;
static pthread_mutex_t  g_state_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_t        g_thread;
static int              g_ctrl[2]    = {-1, -1}; /* control pipe: 'Q'=stop, 'R'=reload */
#else
static HANDLE           g_thread     = NULL;
static volatile LONG    g_running    = 0;
static HANDLE           g_ctrl_event = NULL;
static volatile LONG    g_reload_pending = 0;
#endif

/* Only the control thread starts/stops the server. The server thread also
 * observes the stop flag, including between writes to slow connections. */
static int server_running(void) {
#ifdef _WIN32
    return InterlockedCompareExchange(&g_running, 0, 0) != 0;
#else
    pthread_mutex_lock(&g_state_lock);
    int running = g_running;
    pthread_mutex_unlock(&g_state_lock);
    return running;
#endif
}

static void set_running(int running) {
#ifdef _WIN32
    InterlockedExchange(&g_running, running);
#else
    pthread_mutex_lock(&g_state_lock);
    g_running = running;
    pthread_mutex_unlock(&g_state_lock);
#endif
}

/* ── MIME types ────────────────────────────────────────────────────────────── */

static const char *mime_for_path(const char *path) {
    const char *dot = strrchr(path, '.');
    if (!dot) return "application/octet-stream";
    dot++;
    if (strcmp(dot, "html") == 0 || strcmp(dot, "htm") == 0)
        return "text/html; charset=utf-8";
    if (strcmp(dot, "css")  == 0) return "text/css; charset=utf-8";
    if (strcmp(dot, "js") == 0 || strcmp(dot, "mjs") == 0)
        return "text/javascript; charset=utf-8";
    if (strcmp(dot, "wasm") == 0) return "application/wasm";
    if (strcmp(dot, "json") == 0) return "application/json";
    if (strcmp(dot, "xml")  == 0) return "application/xml";
    if (strcmp(dot, "png")  == 0) return "image/png";
    if (strcmp(dot, "jpg")  == 0 || strcmp(dot, "jpeg") == 0)
        return "image/jpeg";
    if (strcmp(dot, "gif")  == 0) return "image/gif";
    if (strcmp(dot, "svg")  == 0) return "image/svg+xml";
    if (strcmp(dot, "ico")  == 0) return "image/x-icon";
    if (strcmp(dot, "woff") == 0) return "font/woff";
    if (strcmp(dot, "woff2")== 0) return "font/woff2";
    if (strcmp(dot, "ttf")  == 0) return "font/ttf";
    if (strcmp(dot, "txt")  == 0) return "text/plain; charset=utf-8";
    return "application/octet-stream";
}

static int is_html_mime(const char *mime) {
    return strncmp(mime, "text/html", 9) == 0;
}

/* ── socket helpers ────────────────────────────────────────────────────────── */

static int set_nonblocking(sock_t fd, int enabled) {
#ifdef _WIN32
    u_long mode = enabled ? 1 : 0;
    return ioctlsocket(fd, FIONBIO, &mode) == 0;
#else
    int flags = fcntl(fd, F_GETFL, 0);
    return flags >= 0 &&
           fcntl(fd, F_SETFL, enabled ? flags | O_NONBLOCK : flags & ~O_NONBLOCK) == 0;
#endif
}

static void set_socket_timeouts(sock_t fd, int recv_ms, int send_ms) {
#ifdef _WIN32
    DWORD r = (DWORD)recv_ms;
    DWORD s = (DWORD)send_ms;
    (void)setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, (const char *)&r, sizeof(r));
    (void)setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, (const char *)&s, sizeof(s));
#else
    struct timeval rtv;
    rtv.tv_sec = recv_ms / 1000;
    rtv.tv_usec = (recv_ms % 1000) * 1000;
    struct timeval stv;
    stv.tv_sec = send_ms / 1000;
    stv.tv_usec = (send_ms % 1000) * 1000;
    (void)setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &rtv, sizeof(rtv));
    (void)setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &stv, sizeof(stv));
#endif
}

/* Write all len bytes to fd, retrying on EINTR and short writes.
 * Returns 1 on success, 0 on write error or closed peer. */
static int write_all(sock_t fd, const char *buf, size_t len) {
    size_t sent = 0;
    while (sent < len) {
        if (!server_running()) return 0;
        sock_rw_t n = sock_write(fd, buf + sent, len - sent);
#ifdef _WIN32
        if (n <= 0) return 0;
#else
        if (n < 0) {
            if (errno == EINTR) continue;
            return 0;
        }
        if (n == 0) return 0;
#endif
        sent += (size_t)n;
    }
    return 1;
}

/* ── URL decode ────────────────────────────────────────────────────────────── */

static int hex_val(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
    if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
    return -1;
}

/* Percent-decode a URL path segment sequence. Does not turn '+' into space
 * because '+' is a literal character in URL paths (only space in form queries).
 * Returns 1 on success, 0 on malformed percent-encoding, embedded NUL, or overflow. */
static int url_decode_path(const char *src, char *dst, size_t dst_size) {
    size_t di = 0;
    for (size_t si = 0; src[si]; si++) {
        if (di + 1 >= dst_size) return 0;
        if (src[si] == '%') {
            int hi = src[si + 1] ? hex_val(src[si + 1]) : -1;
            int lo = (hi >= 0 && src[si + 2]) ? hex_val(src[si + 2]) : -1;
            if (hi < 0 || lo < 0) return 0;
            unsigned char ch = (unsigned char)((hi << 4) | lo);
            if (ch == 0) return 0; /* reject embedded NUL */
            dst[di++] = (char)ch;
            si += 2;
        } else {
            dst[di++] = src[si];
        }
    }
    dst[di] = '\0';
    return 1;
}

/* ── safe path resolution ──────────────────────────────────────────────────── */

#ifndef _WIN32
/* Verify candidate resolves via realpath() inside g_root.
 * Returns 1 if contained, 0 if missing or outside g_root. */
static int verify_contained_realpath(const char *candidate) {
    char *real_root = realpath(g_root, NULL);
    if (!real_root) return 0;
    char *real_cand = realpath(candidate, NULL);
    if (!real_cand) {
        free(real_root);
        return 0;
    }
    size_t rlen = strlen(real_root);
    int ok = 0;
    if (rlen == 1 && real_root[0] == '/') {
        ok = real_cand[0] == '/';
    } else if (strncmp(real_cand, real_root, rlen) == 0) {
        ok = real_cand[rlen] == '\0' || real_cand[rlen] == '/';
    }
    free(real_cand);
    free(real_root);
    return ok;
}
#endif

/* Returns 1 if fs_path safely resolves inside root, 0 otherwise. */
static int resolve_path(const char *url_path, char *fs_path, size_t fs_size) {
    char decoded[PATH_MAX_SIZE];
    if (!url_decode_path(url_path, decoded, sizeof(decoded))) return 0;

    /* require rooted path; reject protocol-relative // and backslashes */
    if (decoded[0] != '/' || decoded[1] == '/') return 0;
    for (size_t i = 0; decoded[i]; i++) {
        if (decoded[i] == '\\') return 0;
        /* reject any exact ".." path segment */
        if (decoded[i] == '/' &&
            decoded[i + 1] == '.' &&
            decoded[i + 2] == '.' &&
            (decoded[i + 3] == '/' || decoded[i + 3] == '\0')) {
            return 0;
        }
    }

    int written;
    size_t root_len = strlen(g_root);
    int ends_with_sep = g_root[root_len - 1] == '/';
#ifdef _WIN32
    ends_with_sep = ends_with_sep || g_root[root_len - 1] == '\\';
#endif
    written = snprintf(fs_path, fs_size, "%s%s", g_root, decoded + ends_with_sep);
    if (written < 0 || (size_t)written >= fs_size) return 0;

    if (strncmp(fs_path, g_root, root_len) != 0) return 0;
    if (!ends_with_sep &&
        fs_path[root_len] != '\0' &&
        fs_path[root_len] != '/') {
        return 0;
    }
    return 1;
}

/* ── file-serving response ─────────────────────────────────────────────────── */

static void send_plain_404(sock_t fd, int is_head) {
    size_t header_len = (size_t)(strstr(NOT_FOUND, "\r\n\r\n") + 4 - NOT_FOUND);
    write_all(fd, NOT_FOUND, is_head ? header_len : strlen(NOT_FOUND));
}

static void send_file(sock_t fd, const char *fs_path, int is_head, const char *status) {
    const char *mime = mime_for_path(fs_path);
    int inject = is_html_mime(mime);
    size_t script_len = inject ? strlen(RELOAD_SCRIPT) : 0;

    FILE *f = fopen(fs_path, "rb");
    if (!f) {
        send_plain_404(fd, is_head);
        return;
    }

    /* read entire file */
    if (fseek(f, 0, SEEK_END) != 0) {
        fclose(f);
        send_plain_404(fd, is_head);
        return;
    }
    long file_size = ftell(f);
    if (file_size < 0 || fseek(f, 0, SEEK_SET) != 0) {
        fclose(f);
        send_plain_404(fd, is_head);
        return;
    }

    char *body = (char *)malloc((size_t)file_size + script_len + 1);
    if (!body) {
        fclose(f);
        send_plain_404(fd, is_head);
        return;
    }

    size_t nread = fread(body, 1, (size_t)file_size, f);
    fclose(f);
    body[nread] = '\0';

    size_t content_len = nread;
    size_t inject_at   = nread; /* default: append */

    if (inject) {
        /* find the last </body> case-insensitively so inline scripts are untouched */
        for (size_t i = nread; i >= 7; i--) {
            size_t pos = i - 7;
            if (body[pos]   == '<' &&
                body[pos+1] == '/' &&
                (body[pos+2]=='b'||body[pos+2]=='B') &&
                (body[pos+3]=='o'||body[pos+3]=='O') &&
                (body[pos+4]=='d'||body[pos+4]=='D') &&
                (body[pos+5]=='y'||body[pos+5]=='Y')) {
                size_t end = pos + 6;
                while (end < nread && strchr(" \t\r\n\f", body[end]) && body[end]) end++;
                if (end < nread && body[end] == '>') {
                    inject_at = pos;
                    break;
                }
            }
        }
        /* shift body[inject_at..] right by script_len */
        memmove(body + inject_at + script_len, body + inject_at, nread - inject_at + 1);
        memcpy(body + inject_at, RELOAD_SCRIPT, script_len);
        content_len = nread + script_len;
    }

    char header[512];
    int hlen = snprintf(header, sizeof(header),
        "HTTP/1.1 %s\r\n"
        "Content-Type: %s\r\n"
        "Content-Length: %zu\r\n"
        "Cache-Control: no-store\r\n"
        "Connection: close\r\n"
        "\r\n",
        status, mime, content_len);
    if (hlen > 0 && (size_t)hlen < sizeof(header)) {
        if (write_all(fd, header, (size_t)hlen) && !is_head) {
            (void)write_all(fd, body, content_len);
        }
    }
    free(body);
}

/* ── SSE helpers (called exclusively on the server thread) ─────────────────── */

static void flush_sse_reload(void) {
    for (int i = 0; i < g_sse_count; ) {
        if (!write_all(g_sse_fds[i], RELOAD_EVENT, strlen(RELOAD_EVENT))) {
            sock_close(g_sse_fds[i]);
            g_sse_fds[i] = g_sse_fds[--g_sse_count];
        } else {
            i++;
        }
    }
}

static void close_all_sse_clients(void) {
    for (int i = 0; i < g_sse_count; i++) {
        sock_close(g_sse_fds[i]);
    }
    g_sse_count = 0;
}

/* ── request handler (called exclusively on the server thread) ─────────────── */

static int is_contained(const char *path) {
#ifdef _WIN32
    // Reject reparse points inside the output root, including junctions.
    char part[PATH_MAX_SIZE];
    size_t len = strlen(path);
    memcpy(part, path, len + 1);
    for (size_t i = strlen(g_root); i <= len; i++) {
        if (part[i] != '/' && part[i] != '\0') continue;
        char saved = part[i];
        part[i] = '\0';
        DWORD attrs = GetFileAttributesA(part);
        part[i] = saved;
        if (attrs == INVALID_FILE_ATTRIBUTES || (attrs & FILE_ATTRIBUTE_REPARSE_POINT)) return 0;
    }
    return 1;
#else
    return verify_contained_realpath(path);
#endif
}

static void send_not_found(sock_t fd, int is_head) {
    char fallback[PATH_MAX_SIZE];
    struct stat st;
    if (resolve_path("/404.html", fallback, sizeof(fallback)) &&
        stat(fallback, &st) == 0 && S_ISREG(st.st_mode) && is_contained(fallback)) {
        send_file(fd, fallback, is_head, "404 Not Found");
    } else {
        send_plain_404(fd, is_head);
    }
}

static void handle_request(sock_t client_fd, const char *buf) {
    /* parse first line: METHOD SP path SP HTTP/... */
    char method[16] = {0};
    char url_path[PATH_MAX_SIZE] = {0};
    if (sscanf(buf, "%15s %4095s", method, url_path) != 2) {
        (void)write_all(client_fd, BAD_REQUEST, strlen(BAD_REQUEST));
        sock_close(client_fd);
        return;
    }

    int is_head = strcmp(method, "HEAD") == 0;
    if (!is_head && strcmp(method, "GET") != 0) {
        (void)write_all(client_fd, METHOD_NOT_ALLOWED, strlen(METHOD_NOT_ALLOWED));
        sock_close(client_fd);
        return;
    }

    /* strip raw query string from path for routing (before percent-decoding) */
    char clean_path[PATH_MAX_SIZE];
    strncpy(clean_path, url_path, sizeof(clean_path) - 1);
    clean_path[sizeof(clean_path) - 1] = '\0';
    char *q = strchr(clean_path, '?');
    if (q) *q = '\0';

    /* SSE reload endpoint */
    if (strcmp(clean_path, "/__lattice_reload") == 0) {
        if (!write_all(client_fd, SSE_HEADERS, strlen(SSE_HEADERS))) {
            sock_close(client_fd);
            return;
        }
        if (is_head) {
            sock_close(client_fd);
            return;
        }
        if (!write_all(client_fd, ": connected\n\n", 13)) {
            sock_close(client_fd);
            return;
        }
        if (g_sse_count < MAX_SSE_CLIENTS) {
            set_socket_timeouts(client_fd, 1000, 1000);
            g_sse_fds[g_sse_count++] = client_fd;
        } else {
            sock_close(client_fd);
        }
        return;
    }

    /* static file */
    char fs_path[PATH_MAX_SIZE];
    if (!resolve_path(clean_path, fs_path, sizeof(fs_path))) {
        send_not_found(client_fd, is_head);
        sock_close(client_fd);
        return;
    }

    /* stat to check existence and file type */
    struct stat st;
    if (stat(fs_path, &st) != 0) {
        send_not_found(client_fd, is_head);
        sock_close(client_fd);
        return;
    }

    if (!is_contained(fs_path)) {
        send_not_found(client_fd, is_head);
        sock_close(client_fd);
        return;
    }
    if (S_ISDIR(st.st_mode)) {
        size_t len = strlen(fs_path);
        if (fs_path[len - 1] != '/' && fs_path[len - 1] != '\\') {
            char header[PATH_MAX_SIZE + 128];
            int n = snprintf(header, sizeof(header),
                "HTTP/1.1 301 Moved Permanently\r\nLocation: %s/%s\r\n"
                "Content-Length: 0\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
                clean_path, q ? url_path + (q - clean_path) : "");
            if (n > 0 && (size_t)n < sizeof(header)) write_all(client_fd, header, (size_t)n);
            sock_close(client_fd);
            return;
        }
        if (len + sizeof("index.html") > sizeof(fs_path)) {
            send_not_found(client_fd, is_head);
            sock_close(client_fd);
            return;
        }
        memcpy(fs_path + len, "index.html", sizeof("index.html"));
        if (stat(fs_path, &st) != 0 || !is_contained(fs_path)) {
            send_not_found(client_fd, is_head);
            sock_close(client_fd);
            return;
        }
    }
    if (S_ISREG(st.st_mode)) send_file(client_fd, fs_path, is_head, "200 OK");
    else send_not_found(client_fd, is_head);
    sock_close(client_fd);
}

/* Keep incomplete request headers in the readiness loop alongside SSE clients.
 * Only the server thread owns these slots and transfers a completed socket to
 * handle_request, which either closes it or retains it as an SSE connection. */
typedef struct {
    sock_t fd;
    size_t used;
    uint64_t deadline;
    char bytes[REQ_BUF_SIZE];
} pending_request;

static pending_request pending[MAX_PENDING];
static int pending_count;

static uint64_t monotonic_ms(void) {
#ifdef _WIN32
    return GetTickCount64();
#else
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000 + (uint64_t)t.tv_nsec / 1000000;
#endif
}

static void accept_request(void) {
    sock_t fd = accept(g_listen_fd, NULL, NULL);
    if (fd == INVALID_SOCK) return;
    if (pending_count == MAX_PENDING || !set_nonblocking(fd, 1)) {
        sock_close(fd);
        return;
    }
    set_socket_timeouts(fd, 500, 2000);
    pending_request *r = &pending[pending_count++];
    r->fd = fd;
    r->used = 0;
    r->deadline = monotonic_ms() + REQUEST_TIMEOUT_MS;
}

static void service_pending(int i, int readable, uint64_t now) {
    pending_request *r = &pending[i];
    if (now >= r->deadline) {
        sock_close(r->fd);
    } else if (readable) {
        sock_rw_t n = sock_read(r->fd, r->bytes + r->used, sizeof(r->bytes) - 1 - r->used);
        if (n > 0) {
            size_t previous = r->used;
            r->used += (size_t)n;
            r->bytes[r->used] = '\0';
            // The delimiter may straddle two reads.
            if (strstr(r->bytes + (previous > 3 ? previous - 3 : 0), "\r\n\r\n")) {
                if (set_nonblocking(r->fd, 0)) handle_request(r->fd, r->bytes);
                else sock_close(r->fd);
            } else if (r->used < sizeof(r->bytes) - 1) {
                return;
            } else {
                write_all(r->fd, BAD_REQUEST, strlen(BAD_REQUEST));
                sock_close(r->fd);
            }
        } else {
            if (n < 0) {
#ifdef _WIN32
                int err = WSAGetLastError();
                if (err == WSAEWOULDBLOCK || err == WSAEINTR) return;
#else
                if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) return;
#endif
            }
            sock_close(r->fd);
        }
    } else {
        return;
    }
    --pending_count;
    if (i != pending_count) pending[i] = pending[pending_count];
}

static void close_all_pending(void) {
    while (pending_count > 0) sock_close(pending[--pending_count].fd);
}

/* ── server thread ─────────────────────────────────────────────────────────── */

#ifndef _WIN32
static void *server_thread_func(void *arg) {
    (void)arg;
    while (server_running()) {
        struct pollfd pfds[MAX_SSE_CLIENTS + MAX_PENDING + 2];
        int sse_snapshot = g_sse_count;

        pfds[0].fd = g_ctrl[0];
        pfds[0].events = POLLIN;
        pfds[0].revents = 0;

        pfds[1].fd = g_listen_fd;
        pfds[1].events = POLLIN;
        pfds[1].revents = 0;

        for (int i = 0; i < sse_snapshot; i++) {
            pfds[2 + i].fd = g_sse_fds[i];
            pfds[2 + i].events = POLLIN;
            pfds[2 + i].revents = 0;
        }

        int pending_base = 2 + sse_snapshot;
        for (int i = 0; i < pending_count; i++) {
            pfds[pending_base + i] = (struct pollfd){ .fd = pending[i].fd, .events = POLLIN };
        }
        int ret = poll(pfds, (nfds_t)(pending_base + pending_count), 200);
        if (ret < 0) {
            if (errno == EINTR) continue;
            break;
        }

        /* control commands from main thread ('Q'=stop, 'R'=reload) */
        if (pfds[0].revents & POLLIN) {
            char cmds[64];
            int want_stop = 0;
            int want_reload = 0;
            for (;;) {
                ssize_t r = read(g_ctrl[0], cmds, sizeof(cmds));
                if (r <= 0) break;
                for (ssize_t k = 0; k < r; k++) {
                    if (cmds[k] == CTRL_CMD_STOP) want_stop = 1;
                    else if (cmds[k] == CTRL_CMD_RELOAD) want_reload = 1;
                }
            }
            if (want_stop) break;
            if (want_reload) flush_sse_reload();
        }

        /* detect disconnected SSE clients from this poll snapshot first */
        for (int i = 0; i < sse_snapshot; i++) {
            short ev = pfds[2 + i].revents;
            if (!ev) continue;
            int dead = (ev & (POLLHUP | POLLERR | POLLNVAL)) != 0;
            if (!dead && (ev & POLLIN)) {
                char tmp[8];
                ssize_t r = recv(pfds[2 + i].fd, tmp, sizeof(tmp), MSG_DONTWAIT);
                if (r == 0 || (r < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR)) {
                    dead = 1;
                }
            }
            if (dead) {
                sock_t dead_fd = pfds[2 + i].fd;
                for (int j = 0; j < g_sse_count; j++) {
                    if (g_sse_fds[j] == dead_fd) {
                        sock_close(g_sse_fds[j]);
                        g_sse_fds[j] = g_sse_fds[--g_sse_count];
                        break;
                    }
                }
            }
        }

        uint64_t now = monotonic_ms();
        for (int i = pending_count - 1; i >= 0; i--) {
            service_pending(i, pfds[pending_base + i].revents != 0, now);
        }
        /* accept new connection */
        if (pfds[1].revents & POLLIN) {
            accept_request();
        }
    }
    close_all_pending();
    close_all_sse_clients();
    return NULL;
}
#else
static DWORD WINAPI server_thread_func(LPVOID arg) {
    (void)arg;
    while (server_running()) {
        if (WaitForSingleObject(g_ctrl_event, 0) == WAIT_OBJECT_0) {
            if (!server_running()) break;
            if (InterlockedExchange(&g_reload_pending, 0) != 0) {
                flush_sse_reload();
            }
        }

        fd_set rfds;
        FD_ZERO(&rfds);
        FD_SET(g_listen_fd, &rfds);
        for (int i = 0; i < g_sse_count; i++) FD_SET(g_sse_fds[i], &rfds);

        for (int i = 0; i < pending_count; i++) FD_SET(pending[i].fd, &rfds);

        struct timeval tv = {0, 100000};
        int ret = select(0, &rfds, NULL, NULL, &tv);
        if (WaitForSingleObject(g_ctrl_event, 0) == WAIT_OBJECT_0) {
            if (!server_running()) break;
            if (InterlockedExchange(&g_reload_pending, 0) != 0) {
                flush_sse_reload();
            }
        }
        if (ret < 0) continue;

        for (int i = 0; i < g_sse_count; ) {
            if (FD_ISSET(g_sse_fds[i], &rfds)) {
                char tmp[8];
                int r = recv(g_sse_fds[i], tmp, sizeof(tmp), 0);
                if (r <= 0) {
                    closesocket(g_sse_fds[i]);
                    g_sse_fds[i] = g_sse_fds[--g_sse_count];
                    continue;
                }
            }
            i++;
        }

        uint64_t now = monotonic_ms();
        for (int i = pending_count - 1; i >= 0; i--) {
            service_pending(i, FD_ISSET(pending[i].fd, &rfds), now);
        }
        if (FD_ISSET(g_listen_fd, &rfds)) {
            accept_request();
        }
    }
    close_all_pending();
    close_all_sse_clients();
    return 0;
}
#endif

/* ── public API ────────────────────────────────────────────────────────────── */

/* Returns 1 on success, 0 on failure.
 * Port 0 is allowed here so internal harnesses (e.g. tests/browser/native-server.c)
 * can request an OS-assigned loopback port; CLI port validation still enforces 1..65535. */
int lattice_serve_start(int port, const char *root) {
    if (server_running()) return 0; /* already running */
    if (port < 0 || port > 65535) return 0;
    if (!root || root[0] == '\0' || strlen(root) >= PATH_MAX_SIZE) return 0;
    strncpy(g_root, root, PATH_MAX_SIZE - 1);
    g_root[PATH_MAX_SIZE - 1] = '\0';

    struct stat root_stat;
    if (stat(g_root, &root_stat) == 0 && !S_ISDIR(root_stat.st_mode)) return 0;

    /* Strip trailing separators while preserving filesystem roots. */
    size_t rlen = strlen(g_root);
    size_t min_root = 1;
#ifdef _WIN32
    if (rlen >= 3 && g_root[1] == ':' && (g_root[2] == '/' || g_root[2] == '\\')) min_root = 3;
#endif
    while (rlen > min_root && (g_root[rlen - 1] == '/' || g_root[rlen - 1] == '\\')) {
        g_root[--rlen] = '\0';
    }

#ifdef _WIN32
    WSADATA wsa;
    if (WSAStartup(MAKEWORD(2, 2), &wsa) != 0) return 0;
    g_ctrl_event = CreateEvent(NULL, FALSE, FALSE, NULL);
    if (!g_ctrl_event) {
        WSACleanup();
        return 0;
    }
    g_reload_pending = 0;
#else
    signal(SIGPIPE, SIG_IGN);
#endif

    g_listen_fd = socket(AF_INET, SOCK_STREAM, 0);
    if (g_listen_fd == INVALID_SOCK) {
#ifdef _WIN32
        CloseHandle(g_ctrl_event); g_ctrl_event = NULL;
        WSACleanup();
#endif
        return 0;
    }

    int one = 1;
#ifdef _WIN32
    /* SO_REUSEADDR on Winsock allows a second listener to bind this port. */
    (void)setsockopt(g_listen_fd, SOL_SOCKET, SO_EXCLUSIVEADDRUSE,
                     (const char *)&one, sizeof(one));
#else
    (void)setsockopt(g_listen_fd, SOL_SOCKET, SO_REUSEADDR,
                     (const char *)&one, sizeof(one));
#endif

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family      = AF_INET;
    addr.sin_port        = htons((uint16_t)port);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

    if (!set_nonblocking(g_listen_fd, 1) ||
        bind(g_listen_fd, (struct sockaddr *)&addr, sizeof(addr)) != 0 ||
        listen(g_listen_fd, 16) != 0) {
        sock_close(g_listen_fd);
        g_listen_fd = INVALID_SOCK;
#ifdef _WIN32
        CloseHandle(g_ctrl_event); g_ctrl_event = NULL;
        WSACleanup();
#endif
        return 0;
    }

#ifndef _WIN32
    if (pipe(g_ctrl) != 0) {
        sock_close(g_listen_fd);
        g_listen_fd = INVALID_SOCK;
        return 0;
    }
    for (int k = 0; k < 2; k++) {
        int fl = fcntl(g_ctrl[k], F_GETFL, 0);
        if (fl >= 0) (void)fcntl(g_ctrl[k], F_SETFL, fl | O_NONBLOCK);
    }
#endif

    g_sse_count = 0;
    set_running(1);

#ifndef _WIN32
    if (pthread_create(&g_thread, NULL, server_thread_func, NULL) != 0) {
        set_running(0);
        sock_close(g_listen_fd);
        g_listen_fd = INVALID_SOCK;
        close(g_ctrl[0]); g_ctrl[0] = -1;
        close(g_ctrl[1]); g_ctrl[1] = -1;
        return 0;
    }
#else
    g_thread = CreateThread(NULL, 0, server_thread_func, NULL, 0, NULL);
    if (!g_thread) {
        set_running(0);
        sock_close(g_listen_fd);
        g_listen_fd = INVALID_SOCK;
        CloseHandle(g_ctrl_event); g_ctrl_event = NULL;
        WSACleanup();
        return 0;
    }
#endif
    return 1;
}

/* Send SSE reload event to all connected clients via the server thread. */
void lattice_serve_broadcast_reload(void) {
    if (!server_running()) return;
#ifndef _WIN32
    if (g_ctrl[1] >= 0) {
        char b = CTRL_CMD_RELOAD;
        (void)write(g_ctrl[1], &b, 1);
    }
#else
    if (g_ctrl_event) {
        InterlockedExchange(&g_reload_pending, 1);
        SetEvent(g_ctrl_event);
    }
#endif
}

/* Stop the server and release resources. */
void lattice_serve_stop(void) {
    if (!server_running()) return;
    set_running(0);
#ifndef _WIN32
    if (g_ctrl[1] >= 0) {
        char b = CTRL_CMD_STOP;
        (void)write(g_ctrl[1], &b, 1);
    }
    pthread_join(g_thread, NULL);
    close(g_ctrl[0]); g_ctrl[0] = -1;
    close(g_ctrl[1]); g_ctrl[1] = -1;
    sock_close(g_listen_fd);
    g_listen_fd = INVALID_SOCK;
#else
    SetEvent(g_ctrl_event);
    /* Keep sockets and control handles alive until their owner has exited. */
    WaitForSingleObject(g_thread, INFINITE);
    CloseHandle(g_thread); g_thread = NULL;
    closesocket(g_listen_fd); g_listen_fd = INVALID_SOCK;
    CloseHandle(g_ctrl_event); g_ctrl_event = NULL;
    WSACleanup();
#endif
}

/* Returns 1 if server is currently running. */
int lattice_serve_is_running(void) {
    return server_running();
}
