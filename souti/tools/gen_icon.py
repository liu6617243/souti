import math, os, struct, zlib

W = H = 1024


def clamp(v, a, b):
    return a if v < a else (b if v > b else v)


def lerp(a, b, t):
    return a + (b - a) * t


def seg_dist(px, py, ax, ay, bx, by):
    vx = bx - ax
    vy = by - ay
    wx = px - ax
    wy = py - ay
    c1 = wx * vx + wy * vy
    c2 = vx * vx + vy * vy
    t = clamp(c1 / c2, 0.0, 1.0) if c2 > 0 else 0.0
    dx = wx - t * vx
    dy = wy - t * vy
    return math.sqrt(dx * dx + dy * dy)


img = bytearray(W * H * 3)

# 背景：蓝紫渐变 + 左上高光 + 右下暗角
for y in range(H):
    row = y * W * 3
    for x in range(W):
        t = (x + y) / 2046.0
        r = lerp(24, 98, t)
        g = lerp(86, 40, t)
        b = lerp(255, 224, t)
        dx = x - 300
        dy = y - 200
        d = math.sqrt(dx * dx + dy * dy)
        if d < 820:
            a = 0.22 * (1 - d / 820) ** 2
            r = lerp(r, 255, a)
            g = lerp(g, 255, a)
            b = lerp(b, 255, a)
        dx = x - 1024
        dy = y - 1024
        d = math.sqrt(dx * dx + dy * dy)
        if d < 1000:
            a = 0.22 * (1 - d / 1000) ** 2
            r = lerp(r, 10, a)
            g = lerp(g, 10, a)
            b = lerp(b, 40, a)
        i = row + x * 3
        img[i] = int(r)
        img[i + 1] = int(g)
        img[i + 2] = int(b)

CX, CY = 452.0, 452.0
R_OUT = 252.0
R_IN = 190.0
R_MID = (R_OUT + R_IN) / 2.0
RING_HALF = (R_OUT - R_IN) / 2.0

HAND_AX = CX + R_MID * 0.7071
HAND_AY = CY + R_MID * 0.7071
HAND_BX, HAND_BY = 806.0, 806.0
HAND_HALF = 38.0

CHK_A = (376.0, 458.0)
CHK_B = (432.0, 514.0)
CHK_C = (548.0, 394.0)
CHK_HALF = 27.0

X0, X1, Y0, Y1 = 160, 870, 160, 870

for y in range(Y0, Y1):
    row = y * W * 3
    for x in range(X0, X1):
        px = x + 0.5
        py = y + 0.5
        dx = px - CX
        dy = py - CY
        dc = math.sqrt(dx * dx + dy * dy)
        sdf_ring = abs(dc - R_MID) - RING_HALF
        sdf_lens = dc - R_IN
        sdf_handle = seg_dist(px, py, HAND_AX, HAND_AY, HAND_BX, HAND_BY) - HAND_HALF
        d1 = seg_dist(px, py, CHK_A[0], CHK_A[1], CHK_B[0], CHK_B[1])
        d2 = seg_dist(px, py, CHK_B[0], CHK_B[1], CHK_C[0], CHK_C[1])
        sdf_check = min(d1, d2) - CHK_HALF

        i = row + x * 3
        r = img[i]
        g = img[i + 1]
        b = img[i + 2]

        # 阴影（环、手柄，整体下移 20px 软化）
        sdf_shadow = min(sdf_ring, sdf_handle)
        if sdf_shadow < 40:
            a = 0.26 * clamp((40.0 - sdf_shadow) / 40.0, 0.0, 1.0)
            if a > 0:
                r = lerp(r, 0, a)
                g = lerp(g, 0, a)
                b = lerp(b, 0, a)

        # 镜片内半透明填充
        if sdf_lens < 1:
            a = clamp(0.5 - sdf_lens, 0.0, 1.0) * 0.16
            if a > 0:
                r = lerp(r, 255, a)
                g = lerp(g, 255, a)
                b = lerp(b, 255, a)

        # 环、手柄、对勾（白色）
        sdf_white = min(sdf_ring, sdf_handle, sdf_check)
        if sdf_white < 1:
            a = clamp(0.5 - sdf_white, 0.0, 1.0)
            if a > 0:
                r = lerp(r, 255, a)
                g = lerp(g, 255, a)
                b = lerp(b, 255, a)

        img[i] = int(clamp(r, 0, 255))
        img[i + 1] = int(clamp(g, 0, 255))
        img[i + 2] = int(clamp(b, 0, 255))


def write_png(path, w, h, rgb):
    raw = bytearray()
    stride = w * 3
    for y in range(h):
        raw.append(0)
        raw += rgb[y * stride:(y + 1) * stride]

    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    sig = b"\x89PNG\r\n\x1a\n"
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    png = sig + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


out = os.path.join("souti", "SouTi", "Assets.xcassets", "AppIcon.appiconset", "AppIcon-1024.png")
write_png(out, W, H, img)
print("written:", out, os.path.getsize(out), "bytes")
