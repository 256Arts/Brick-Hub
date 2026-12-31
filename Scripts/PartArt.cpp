// Offline orthographic renderer for generate-part-art.py. No app dependency.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <vector>

namespace {
constexpr int samples = 4, size = 160, width = size * samples;
struct Vec {
    double x, y, z;
    Vec operator-(Vec b) const { return {x-b.x, y-b.y, z-b.z}; }
    double dot(Vec b) const { return x*b.x + y*b.y + z*b.z; }
};
struct Pixel {
    double depth = -1e30;
    Vec normal = {};
    bool ink = false;
    bool visible() const { return depth > -1e30; }
};

// Faces can be wound either way: point normals at the camera after projection.
void triangle(Pixel *buffer, Vec p, Vec q, Vec r) {
    Vec b = q-p, d = r-p;
    Vec n{b.y*d.z-b.z*d.y, b.z*d.x-b.x*d.z, b.x*d.y-b.y*d.x};
    if (std::abs(n.z) < 1e-9) return;
    double k = std::copysign(1/std::sqrt(n.dot(n)), n.z);
    Vec normal{n.x*k, n.y*k, n.z*k};
    int x0 = std::max(0, int(std::min({p.x,q.x,r.x})));
    int y0 = std::max(0, int(std::min({p.y,q.y,r.y})));
    int x1 = std::min(width-1, int(std::max({p.x,q.x,r.x})));
    int y1 = std::min(width-1, int(std::max({p.y,q.y,r.y})));
    for (int y = y0; y <= y1; ++y) {
        for (int x = x0; x <= x1; ++x) {
            double i = ((x-p.x)*d.y-(y-p.y)*d.x)/n.z;
            double j = ((y-p.y)*b.x-(x-p.x)*b.y)/n.z;
            if (i < -1e-7 || j < -1e-7 || i+j > 1.0000001) continue;
            double z = p.z+i*b.z+j*d.z;
            auto &pixel = buffer[y*width+x];
            if (z > pixel.depth) pixel = {z, normal};
        }
    }
}

bool edge(const Pixel &a, const Pixel &b) {
    return std::abs(a.depth-b.depth) > 9 || (a.visible() && a.normal.dot(b.normal) < 0.664);
}
}

// Input is contiguous (triangle, vertex, coordinate) doubles. The caller fits
// geometry to [16,624] so there is room to stroke the silhouette on both sides.
void render(const double *vertices, int count, uint8_t *out) {
    std::vector<Pixel> pixels(width*width);
    for (int i = 0; i < count; ++i, vertices += 9) {
        auto v = [&](int j) { return Vec{vertices[j], vertices[j+1], vertices[j+2]}; };
        triangle(pixels.data(), v(0), v(3), v(6));
    }
    // Outline sharp creases and depth discontinuities, not triangulation seams.
    for (int y = 3; y < width-3; ++y) {
        for (int x = 3; x < width-3; ++x) {
            auto *p = &pixels[y*width+x];
            if (!edge(*p,p[-1]) && !edge(*p,p[-width])) continue;
            for (int j = -3; j <= 3; ++j)
                for (int i = -3; i <= 3; ++i)
                    if (i*i+j*j <= 10) p[j*width+i].ink = true;
        }
    }
    // Straight-alpha PNG. Red stores lighting independently of the green ink
    // coverage so an app can change line colour or remove the shading entirely.
    for (int y = 0; y < width; y += samples) {
        for (int x = 0; x < width; x += samples, out += 4) {
            int alpha = 0, ink = 0, faces = 0;
            double light = 0;
            for (int j = 0; j < samples; ++j) {
                for (int i = 0; i < samples; ++i) {
                    auto &p = pixels[(y+j)*width+x+i];
                    alpha += p.visible() || p.ink;
                    ink += p.ink;
                    if (p.visible()) {
                        ++faces;
                        light += std::clamp(150 + p.normal.dot({-65,-85,60}), 80., 248.);
                    }
                }
            }
            out[0] = faces ? std::lround(light/faces) : 0;
            out[1] = alpha ? (255*ink+alpha/2)/alpha : 0;
            out[2] = 0;
            out[3] = (255*alpha+8)/16;
        }
    }
}

int main() {
    std::vector<double> triangles(9 * 100000);
    auto n = std::fread(triangles.data(), sizeof(double), triangles.size(), stdin);
    if (n == 0 || n % 9 || std::ferror(stdin)) return 1;
    uint8_t data[size * size * 4];
    render(triangles.data(), n/9, data);
    return std::fwrite(data, 1, sizeof(data), stdout) != sizeof(data);
}
