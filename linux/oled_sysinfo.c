/* SPDX-License-Identifier: BSD-2-Clause
 * Standalone zero-libc RV32 Linux sysinfo daemon for the ACG525-V2 128x64 I2C OLED.
 *
 * Build:
 *   riscv64-unknown-elf-gcc -march=rv32ima -mabi=ilp32 -Os -nostdlib -static \
 *       -ffreestanding -fno-builtin -o oled_sysinfo oled_sysinfo.c
 */

typedef unsigned char  u8;
typedef unsigned short u16;
typedef unsigned int   u32;
typedef int            s32;
typedef unsigned long  usize;

/* Linux RV32 generic syscall numbers (asm-generic/unistd.h) */
#define SYS_ioctl      29
#define SYS_openat     56
#define SYS_close      57
#define SYS_read       63
#define SYS_write      64
#define SYS_exit       93
#define SYS_nanosleep  101
#define SYS_clock_nanosleep_time64 407

#define AT_FDCWD       (-100)
#define O_RDONLY       0
#define O_RDWR         2
#define I2C_SLAVE      0x0703

static inline s32 sys1(s32 nr, u32 a0) {
    register u32 r_a0 __asm__("a0") = a0;
    register u32 r_a7 __asm__("a7") = (u32)nr;
    __asm__ volatile("ecall" : "+r"(r_a0) : "r"(r_a7) : "memory");
    return (s32)r_a0;
}

static inline s32 sys3(s32 nr, u32 a0, u32 a1, u32 a2) {
    register u32 r_a0 __asm__("a0") = a0;
    register u32 r_a1 __asm__("a1") = a1;
    register u32 r_a2 __asm__("a2") = a2;
    register u32 r_a7 __asm__("a7") = (u32)nr;
    __asm__ volatile("ecall" : "+r"(r_a0) : "r"(r_a1), "r"(r_a2), "r"(r_a7) : "memory");
    return (s32)r_a0;
}

static inline s32 sys4(s32 nr, u32 a0, u32 a1, u32 a2, u32 a3) {
    register u32 r_a0 __asm__("a0") = a0;
    register u32 r_a1 __asm__("a1") = a1;
    register u32 r_a2 __asm__("a2") = a2;
    register u32 r_a3 __asm__("a3") = a3;
    register u32 r_a7 __asm__("a7") = (u32)nr;
    __asm__ volatile("ecall" : "+r"(r_a0) : "r"(r_a1), "r"(r_a2), "r"(r_a3), "r"(r_a7) : "memory");
    return (s32)r_a0;
}

static s32 k_open(const char *path, u32 flags) {
    return sys4(SYS_openat, (u32)AT_FDCWD, (u32)path, flags, 0);
}
static s32 k_close(s32 fd) { return sys1(SYS_close, (u32)fd); }
static s32 k_read(s32 fd, void *buf, u32 len) { return sys3(SYS_read, (u32)fd, (u32)buf, len); }
static s32 k_write(s32 fd, const void *buf, u32 len) { return sys3(SYS_write, (u32)fd, (u32)buf, len); }
static s32 k_ioctl(s32 fd, u32 req, u32 arg) { return sys3(SYS_ioctl, (u32)fd, req, arg); }
static void k_exit(s32 code) { sys1(SYS_exit, (u32)code); while (1) {} }

struct timespec64 {
    s32 tv_sec_lo;
    s32 tv_sec_hi;
    s32 tv_nsec_lo;
    s32 tv_nsec_hi;
};

static void sleep_ms(u32 ms) {
    struct timespec64 ts;
    ts.tv_sec_lo = (s32)(ms / 1000);
    ts.tv_sec_hi = 0;
    ts.tv_nsec_lo = (s32)((ms % 1000) * 1000000);
    ts.tv_nsec_hi = 0;
    /* CLOCK_MONOTONIC = 1, flags = 0 */
    if (sys4(SYS_clock_nanosleep_time64, 1, 0, (u32)&ts, 0) < 0) {
        u32 ts32[2] = { ms / 1000, (ms % 1000) * 1000000 };
        sys3(SYS_nanosleep, (u32)ts32, 0, 0);
    }
}

/* Minimal 5x7 ASCII font (0x20..0x5F) - 5 columns per glyph, bit 0 = top pixel */
static const u8 font5x7[64][5] = {
    {0x00,0x00,0x00,0x00,0x00}, /* ' ' */
    {0x00,0x00,0x5F,0x00,0x00}, /* '!' */
    {0x00,0x07,0x00,0x07,0x00}, /* '"' */
    {0x14,0x7F,0x14,0x7F,0x14}, /* '#' */
    {0x24,0x2A,0x7F,0x2A,0x12}, /* '$' */
    {0x23,0x13,0x08,0x64,0x62}, /* '%' */
    {0x36,0x49,0x55,0x22,0x50}, /* '&' */
    {0x00,0x05,0x03,0x00,0x00}, /* ''' */
    {0x00,0x1C,0x22,0x41,0x00}, /* '(' */
    {0x00,0x41,0x22,0x1C,0x00}, /* ')' */
    {0x14,0x08,0x3E,0x08,0x14}, /* '*' */
    {0x08,0x08,0x3E,0x08,0x08}, /* '+' */
    {0x00,0x50,0x30,0x00,0x00}, /* ',' */
    {0x08,0x08,0x08,0x08,0x08}, /* '-' */
    {0x00,0x60,0x60,0x00,0x00}, /* '.' */
    {0x20,0x10,0x08,0x04,0x02}, /* '/' */
    {0x3E,0x51,0x49,0x45,0x3E}, /* '0' */
    {0x00,0x42,0x7F,0x40,0x00}, /* '1' */
    {0x42,0x61,0x51,0x49,0x46}, /* '2' */
    {0x21,0x41,0x45,0x4B,0x31}, /* '3' */
    {0x18,0x14,0x12,0x7F,0x10}, /* '4' */
    {0x27,0x45,0x45,0x45,0x39}, /* '5' */
    {0x3C,0x4A,0x49,0x49,0x30}, /* '6' */
    {0x01,0x71,0x09,0x05,0x03}, /* '7' */
    {0x36,0x49,0x49,0x49,0x36}, /* '8' */
    {0x06,0x49,0x49,0x29,0x1E}, /* '9' */
    {0x00,0x36,0x36,0x00,0x00}, /* ':' */
    {0x00,0x56,0x36,0x00,0x00}, /* ';' */
    {0x08,0x14,0x22,0x41,0x00}, /* '<' */
    {0x14,0x14,0x14,0x14,0x14}, /* '=' */
    {0x00,0x41,0x22,0x14,0x08}, /* '>' */
    {0x02,0x01,0x51,0x09,0x06}, /* '?' */
    {0x32,0x49,0x79,0x41,0x3E}, /* '@' */
    {0x7E,0x11,0x11,0x11,0x7E}, /* 'A' */
    {0x7F,0x49,0x49,0x49,0x36}, /* 'B' */
    {0x3E,0x41,0x41,0x41,0x22}, /* 'C' */
    {0x7F,0x41,0x41,0x22,0x1C}, /* 'D' */
    {0x7F,0x49,0x49,0x49,0x41}, /* 'E' */
    {0x7F,0x09,0x09,0x09,0x01}, /* 'F' */
    {0x3E,0x41,0x49,0x49,0x7A}, /* 'G' */
    {0x7F,0x08,0x08,0x08,0x7F}, /* 'H' */
    {0x00,0x41,0x7F,0x41,0x00}, /* 'I' */
    {0x20,0x40,0x41,0x3F,0x01}, /* 'J' */
    {0x7F,0x08,0x14,0x22,0x41}, /* 'K' */
    {0x7F,0x40,0x40,0x40,0x40}, /* 'L' */
    {0x7F,0x02,0x0C,0x02,0x7F}, /* 'M' */
    {0x7F,0x04,0x08,0x10,0x7F}, /* 'N' */
    {0x3E,0x41,0x41,0x41,0x3E}, /* 'O' */
    {0x7F,0x09,0x09,0x09,0x06}, /* 'P' */
    {0x3E,0x41,0x51,0x21,0x5E}, /* 'Q' */
    {0x7F,0x09,0x19,0x29,0x46}, /* 'R' */
    {0x46,0x49,0x49,0x49,0x31}, /* 'S' */
    {0x01,0x01,0x7F,0x01,0x01}, /* 'T' */
    {0x3F,0x40,0x40,0x40,0x3F}, /* 'U' */
    {0x1F,0x20,0x40,0x20,0x1F}, /* 'V' */
    {0x3F,0x40,0x38,0x40,0x3F}, /* 'W' */
    {0x63,0x14,0x08,0x14,0x63}, /* 'X' */
    {0x07,0x08,0x70,0x08,0x07}, /* 'Y' */
    {0x61,0x51,0x49,0x45,0x43}, /* 'Z' */
    {0x00,0x7F,0x41,0x41,0x00}, /* '[' */
    {0x02,0x04,0x08,0x10,0x20}, /* '\' */
    {0x00,0x41,0x41,0x7F,0x00}, /* ']' */
    {0x04,0x02,0x01,0x02,0x04}, /* '^' */
    {0x40,0x40,0x40,0x40,0x40}, /* '_' */
};

static u8 fb[8][128];

static void fb_clear(void) {
    for (int p = 0; p < 8; p++)
        for (int x = 0; x < 128; x++)
            fb[p][x] = 0;
}

static void fb_puts(int page, int x, const char *s, int invert) {
    if (page < 0 || page >= 8) return;
    u8 inv = invert ? 0xFF : 0x00;
    if (invert) {
        for (int i = 0; i < 128; i++) fb[page][i] = 0xFF;
    }
    while (*s && x <= 122) {
        u8 c = (u8)*s++;
        if (c >= 'a' && c <= 'z') c -= 32;
        if (c < 0x20 || c > 0x5F) c = ' ';
        const u8 *g = font5x7[c - 0x20];
        for (int i = 0; i < 5 && x < 128; i++, x++)
            fb[page][x] = g[i] ^ inv;
        if (x < 128)
            fb[page][x++] = inv;
    }
}

static int oled_init(s32 fd) {
    static const u8 init_cmds[] = {
        0x00,       /* control byte: command stream */
        0xAE,       /* display off */
        0x8D, 0x14, /* SSD1306 charge pump */
        0xAD, 0x8B, /* SH1106 DC-DC */
        0x81, 0x60, /* contrast */
        0x20, 0x02, /* page addressing */
        0xA1,       /* segment remap */
        0xC8,       /* COM scan dec */
        0xA4,       /* display RAM */
        0xA6,       /* normal display */
        0xAF        /* display on */
    };
    return k_write(fd, init_cmds, sizeof(init_cmds)) == (s32)sizeof(init_cmds) ? 0 : -1;
}

static void oled_flush(s32 fd) {
    u8 cmd[4];
    u8 pkt[129];
    pkt[0] = 0x40; /* data stream */
    for (int p = 0; p < 8; p++) {
        cmd[0] = 0x00;
        cmd[1] = (u8)(0xB0 | p);
        cmd[2] = 0x00;
        cmd[3] = 0x10;
        k_write(fd, cmd, 4);
        for (int x = 0; x < 128; x++) pkt[1 + x] = fb[p][x];
        k_write(fd, pkt, 129);
    }
}

static int read_file(const char *path, char *buf, int maxlen) {
    s32 fd = k_open(path, O_RDONLY);
    if (fd < 0) { buf[0] = 0; return -1; }
    s32 n = k_read(fd, buf, (u32)(maxlen - 1));
    k_close(fd);
    if (n < 0) { buf[0] = 0; return -1; }
    buf[n] = 0;
    return n;
}

static u32 parse_u32(const char *s) {
    u32 v = 0;
    while (*s == ' ' || *s == '\t') s++;
    while (*s >= '0' && *s <= '9') {
        v = v * 10 + (u32)(*s - '0');
        s++;
    }
    return v;
}

static char *append_str(char *dst, const char *src) {
    while (*src) *dst++ = *src++;
    *dst = 0;
    return dst;
}

static char *append_u32(char *dst, u32 v) {
    char tmp[12];
    int i = 0;
    if (v == 0) { *dst++ = '0'; *dst = 0; return dst; }
    while (v > 0) { tmp[i++] = (char)('0' + (v % 10)); v /= 10; }
    while (i > 0) *dst++ = tmp[--i];
    *dst = 0;
    return dst;
}

static const char *find_str(const char *hay, const char *needle) {
    for (; *hay; hay++) {
        const char *h = hay, *n = needle;
        while (*n && *h == *n) { h++; n++; }
        if (!*n) return hay;
    }
    return 0;
}

static void format_sysinfo(u32 tick) {
    char buf[1024];
    char line[32];
    char *p;

    fb_clear();
    fb_puts(0, 2, "ACG525-V2 RV32 LINUX", 1);
    fb_puts(1, 0, "CPU: VEXRISCV 50MHZ", 0);

    /* Uptime (note: timebase scaled 4x, display real uptime * 4) */
    if (read_file("/proc/uptime", buf, sizeof(buf)) > 0) {
        u32 secs = parse_u32(buf) * 4;
        u32 h = secs / 3600;
        u32 m = (secs % 3600) / 60;
        u32 s = secs % 60;
        p = append_str(line, "UP : ");
        if (h > 0) { p = append_u32(p, h); p = append_str(p, "H "); }
        p = append_u32(p, m); p = append_str(p, "M ");
        if (s < 10) *p++ = '0';
        p = append_u32(p, s); p = append_str(p, "S");
        fb_puts(2, 0, line, 0);
    }

    /* Load average */
    if (read_file("/proc/loadavg", buf, sizeof(buf)) > 0) {
        p = append_str(line, "LD : ");
        int spaces = 0;
        for (int i = 0; buf[i] && i < 16; i++) {
            if (buf[i] == ' ') {
                if (++spaces == 3) break;
            }
            *p++ = buf[i];
        }
        *p = 0;
        fb_puts(3, 0, line, 0);
    }

    /* Memory */
    if (read_file("/proc/meminfo", buf, sizeof(buf)) > 0) {
        const char *mt = find_str(buf, "MemTotal:");
        const char *mf = find_str(buf, "MemFree:");
        u32 tot = mt ? parse_u32(mt + 9) / 1024 : 0;
        u32 fre = mf ? parse_u32(mf + 8) / 1024 : 0;
        p = append_str(line, "MEM: ");
        p = append_u32(p, fre);
        p = append_str(p, "/");
        p = append_u32(p, tot);
        p = append_str(p, "MB FREE");
        fb_puts(4, 0, line, 0);
    }

    /* microSD status */
    if (read_file("/proc/mounts", buf, sizeof(buf)) > 0 && find_str(buf, "/mnt/sd")) {
        fb_puts(5, 0, "SD : /MNT/SD EXT4 OK", 0);
    } else if (read_file("/sys/block/mmcblk0/size", buf, sizeof(buf)) > 0) {
        u32 gb = parse_u32(buf) / 2097152;
        p = append_str(line, "SD : ");
        p = append_u32(p, gb);
        p = append_str(p, "GB READY");
        fb_puts(5, 0, line, 0);
    } else {
        fb_puts(5, 0, "SD : NO CARD", 0);
    }

    /* Ethernet link state */
    if (read_file("/sys/class/net/eth0/operstate", buf, sizeof(buf)) > 0) {
        p = append_str(line, "ETH: ");
        for (int i = 0; buf[i] && buf[i] != '\n' && i < 12; i++) *p++ = buf[i];
        *p = 0;
        fb_puts(6, 0, line, 0);
    } else {
        fb_puts(6, 0, "ETH: LITEETH READY", 0);
    }

    /* Row 7: heartbeat bar */
    for (int x = 0; x < 128; x++) fb[7][x] = 0x10;
    int pos = (int)((tick * 8) % 112);
    for (int x = pos; x < pos + 16; x++) fb[7][x] = 0x7C;
}

void _start(void) {
    s32 fd = k_open("/dev/i2c-0", O_RDWR);
    if (fd < 0) fd = k_open("/dev/i2c-1", O_RDWR);
    if (fd < 0) {
        static const char msg[] = "oled_sysinfo: cannot open /dev/i2c-0\n";
        k_write(2, msg, sizeof(msg) - 1);
        k_exit(1);
    }

    if (k_ioctl(fd, I2C_SLAVE, 0x3C) < 0) {
        static const char msg[] = "oled_sysinfo: I2C_SLAVE 0x3C failed\n";
        k_write(2, msg, sizeof(msg) - 1);
        k_exit(1);
    }

    if (oled_init(fd) < 0) {
        /* Try alternate address 0x3D */
        k_ioctl(fd, I2C_SLAVE, 0x3D);
        oled_init(fd);
    }

    u32 tick = 0;
    while (1) {
        format_sysinfo(tick++);
        oled_flush(fd);
        sleep_ms(300); /* ~1.2s real time at 4x timebase */
    }
}
