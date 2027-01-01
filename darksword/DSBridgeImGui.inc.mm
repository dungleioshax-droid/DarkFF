#pragma mark - Dear ImGui Core & Background-Safe Software Renderer

#include <algorithm>
#include <float.h>

#ifndef IMGUI_DEFINE_MATH_OPERATORS
#define IMGUI_DEFINE_MATH_OPERATORS
#endif
#ifndef IMGUI_DISABLE_OBSOLETE_FUNCTIONS
#define IMGUI_DISABLE_OBSOLETE_FUNCTIONS
#endif

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Weverything"
#include "imgui.h"
#include "imgui.cpp"
#include "imgui_draw.cpp"
#include "imgui_tables.cpp"
#include "imgui_widgets.cpp"
#pragma clang diagnostic pop

struct DSImGuiSoftCanvas {
    ImGuiContext *ctx = nullptr;
    unsigned char *atlasAlpha = nullptr;
    int atlasW = 0;
    int atlasH = 0;
    CGColorSpaceRef colorSpace = nullptr;
    CGContextRef bitmapCtx = nullptr;
    uint32_t *pixels = nullptr;
    int bufW = 0;
    int bufH = 0;
    float scale = 1.5f;
    float widthPt = 0.0f;
    float heightPt = 0.0f;
    double lastFrameTime = 0.0;

    bool init(float renderScale, float fontSizePx) {
        if (ctx) return true;
        scale = renderScale;
        ctx = ImGui::CreateContext();
        if (!ctx) return false;
        ImGui::SetCurrentContext(ctx);
        ImGuiIO &io = ImGui::GetIO();
        io.IniFilename = nullptr;
        io.LogFilename = nullptr;
        io.BackendPlatformName = "DarkFF-iOS";
        io.BackendRendererName = "DarkFF-SoftCG";
        io.ConfigFlags |= ImGuiConfigFlags_IsTouchScreen;
        io.ConfigInputTrickleEventQueue = false;

        ImFontConfig cfg;
        cfg.OversampleH = 2;
        cfg.OversampleV = 2;
        cfg.PixelSnapH = true;
        cfg.RasterizerMultiply = 1.15f;

        float nativePx = fontSizePx * scale;
        static const char * const kSystemFonts[] = {
            "/System/Library/Fonts/CoreUI/SFUI.ttf",
            "/System/Library/Fonts/Core/HelveticaNeue.ttc",
            "/System/Library/Fonts/Core/AvenirNext.ttc",
            "/System/Library/Fonts/Core/Arial.ttf",
            "/System/Library/Fonts/Core/PingFang.ttc",
        };
        ImFont *loadedFont = nullptr;
        for (size_t i = 0; i < sizeof(kSystemFonts) / sizeof(kSystemFonts[0]); i++) {
            if (access(kSystemFonts[i], R_OK) == 0) {
                loadedFont = io.Fonts->AddFontFromFileTTF(
                    kSystemFonts[i], nativePx, &cfg, io.Fonts->GetGlyphRangesDefault());
                if (loadedFont) break;
            }
        }
        if (!loadedFont) {
            cfg.SizePixels = nativePx;
            io.Fonts->AddFontDefault(&cfg);
        }
        io.FontGlobalScale = 1.0f / scale;
        io.Fonts->GetTexDataAsAlpha8(&atlasAlpha, &atlasW, &atlasH);
        io.Fonts->SetTexID((ImTextureID)(uintptr_t)1);

        colorSpace = CGColorSpaceCreateDeviceRGB();
        lastFrameTime = CACurrentMediaTime();
        return (atlasAlpha != nullptr && atlasW > 0 && atlasH > 0 && colorSpace != nullptr);
    }

    void releaseBuffer() {
        if (bitmapCtx) {
            CGContextRelease(bitmapCtx);
            bitmapCtx = nullptr;
        }
        if (pixels) {
            free(pixels);
            pixels = nullptr;
        }
        bufW = 0;
        bufH = 0;
    }

    void destroy() {
        releaseBuffer();
        if (colorSpace) {
            CGColorSpaceRelease(colorSpace);
            colorSpace = nullptr;
        }
        if (ctx) {
            ImGui::DestroyContext(ctx);
            ctx = nullptr;
        }
        atlasAlpha = nullptr;
        atlasW = 0;
        atlasH = 0;
    }

    bool ensureSize(float wPt, float hPt) {
        if (!isfinite(wPt) || !isfinite(hPt) || wPt < 4.0f || hPt < 4.0f) return false;
        widthPt = wPt;
        heightPt = hPt;
        int targetW = (int)ceilf(wPt * scale);
        int targetH = (int)ceilf(hPt * scale);
        if (targetW < 4) targetW = 4;
        if (targetH < 4) targetH = 4;
        if (targetW == bufW && targetH == bufH && bitmapCtx && pixels) {
            return true;
        }
        releaseBuffer();
        size_t bytes = (size_t)targetW * (size_t)targetH * sizeof(uint32_t);
        pixels = (uint32_t *)calloc(1, bytes);
        if (!pixels) return false;
        CGBitmapInfo info = kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst;
        bitmapCtx = CGBitmapContextCreate(
            pixels, (size_t)targetW, (size_t)targetH, 8,
            (size_t)targetW * sizeof(uint32_t), colorSpace, info);
        if (!bitmapCtx) {
            free(pixels);
            pixels = nullptr;
            return false;
        }
        bufW = targetW;
        bufH = targetH;
        return true;
    }

    void beginFrame(float wPt, float hPt) {
        if (!ctx || !ensureSize(wPt, hPt)) return;
        ImGui::SetCurrentContext(ctx);
        ImGuiIO &io = ImGui::GetIO();
        io.DisplaySize = ImVec2(widthPt, heightPt);
        io.DisplayFramebufferScale = ImVec2(scale, scale);
        double now = CACurrentMediaTime();
        double dt = now - lastFrameTime;
        lastFrameTime = now;
        if (!isfinite(dt) || dt <= 0.0 || dt > 0.25) dt = 1.0 / 60.0;
        io.DeltaTime = (float)dt;
        ImGui::NewFrame();
    }

    static inline void blendPixel(uint32_t *dstPtr, uint32_t r, uint32_t g, uint32_t b, uint32_t a) {
        if (a == 0u) return;
        if (a == 255u) {
            *dstPtr = (255u << 24) | (r << 16) | (g << 8) | b;
            return;
        }
        uint32_t invA = 255u - a;
        uint32_t pr = (r * a + 127u) / 255u;
        uint32_t pg = (g * a + 127u) / 255u;
        uint32_t pb = (b * a + 127u) / 255u;
        uint32_t d = *dstPtr;
        uint32_t db = d & 0xFFu;
        uint32_t dg = (d >> 8) & 0xFFu;
        uint32_t dr = (d >> 16) & 0xFFu;
        uint32_t da = (d >> 24) & 0xFFu;
        uint32_t outB = pb + ((db * invA + 127u) / 255u);
        uint32_t outG = pg + ((dg * invA + 127u) / 255u);
        uint32_t outR = pr + ((dr * invA + 127u) / 255u);
        uint32_t outA = a  + ((da * invA + 127u) / 255u);
        if (outB > 255u) outB = 255u;
        if (outG > 255u) outG = 255u;
        if (outR > 255u) outR = 255u;
        if (outA > 255u) outA = 255u;
        *dstPtr = (outA << 24) | (outR << 16) | (outG << 8) | outB;
    }

    inline uint32_t sampleAtlas(float u, float v) const {
        if (!atlasAlpha || atlasW <= 0 || atlasH <= 0) return 255u;
        int tx = (int)(u * (float)atlasW);
        int ty = (int)(v * (float)atlasH);
        if (tx < 0) tx = 0; else if (tx >= atlasW) tx = atlasW - 1;
        if (ty < 0) ty = 0; else if (ty >= atlasH) ty = atlasH - 1;
        return (uint32_t)atlasAlpha[ty * atlasW + tx];
    }

    void rasterizeTriangle(const ImDrawVert &v0, const ImDrawVert &v1, const ImDrawVert &v2,
                           int clipMinX, int clipMinY, int clipMaxX, int clipMaxY,
                           bool hasTex) {
        float x0 = v0.pos.x * scale, y0 = v0.pos.y * scale;
        float x1 = v1.pos.x * scale, y1 = v1.pos.y * scale;
        float x2 = v2.pos.x * scale, y2 = v2.pos.y * scale;

        float area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
        if (fabsf(area) < 1e-4f) return;

        // Ensure positive winding for consistent edge tests.
        const ImDrawVert *a = &v0, *b = &v1, *c = &v2;
        if (area < 0.0f) {
            std::swap(x1, x2);
            std::swap(y1, y2);
            std::swap(b, c);
            area = -area;
        }
        float invArea = 1.0f / area;

        int minX = (int)floorf(fminf(x0, fminf(x1, x2)));
        int minY = (int)floorf(fminf(y0, fminf(y1, y2)));
        int maxX = (int)ceilf(fmaxf(x0, fmaxf(x1, x2))) - 1;
        int maxY = (int)ceilf(fmaxf(y0, fmaxf(y1, y2))) - 1;
        if (minX < clipMinX) minX = clipMinX;
        if (minY < clipMinY) minY = clipMinY;
        if (maxX > clipMaxX) maxX = clipMaxX;
        if (maxY > clipMaxY) maxY = clipMaxY;
        if (minX > maxX || minY > maxY) return;

        bool flatColor = (a->col == b->col && a->col == c->col);
        bool flatUV = (!hasTex) ||
            (fabsf(a->uv.x - b->uv.x) < 1e-5f && fabsf(a->uv.x - c->uv.x) < 1e-5f &&
             fabsf(a->uv.y - b->uv.y) < 1e-5f && fabsf(a->uv.y - c->uv.y) < 1e-5f);

        float dx01 = x1 - x0, dy01 = y1 - y0;
        float dx12 = x2 - x1, dy12 = y2 - y1;
        float dx20 = x0 - x2, dy20 = y0 - y2;

        if (flatColor && flatUV) {
            uint32_t col = a->col;
            uint32_t r = col & 0xFFu;
            uint32_t g = (col >> 8) & 0xFFu;
            uint32_t bl = (col >> 16) & 0xFFu;
            uint32_t al = (col >> 24) & 0xFFu;
            if (hasTex) {
                uint32_t ta = sampleAtlas(a->uv.x, a->uv.y);
                al = (al * ta + 127u) / 255u;
            }
            if (al == 0u) return;

            for (int py = minY; py <= maxY; py++) {
                float fy = (float)py + 0.5f;
                float fx = (float)minX + 0.5f;
                float e0 = dx12 * (fy - y1) - dy12 * (fx - x1);
                float e1 = dx20 * (fy - y2) - dy20 * (fx - x2);
                float e2 = dx01 * (fy - y0) - dy01 * (fx - x0);
                uint32_t *row = pixels + (size_t)py * (size_t)bufW;
                for (int px = minX; px <= maxX; px++) {
                    if (e0 >= 0.0f && e1 >= 0.0f && e2 >= 0.0f) {
                        blendPixel(row + px, r, g, bl, al);
                    }
                    e0 -= dy12;
                    e1 -= dy20;
                    e2 -= dy01;
                }
            }
            return;
        }

        float r0 = (float)(a->col & 0xFFu), g0 = (float)((a->col >> 8) & 0xFFu),
              b0 = (float)((a->col >> 16) & 0xFFu), a0 = (float)((a->col >> 24) & 0xFFu);
        float r1 = (float)(b->col & 0xFFu), g1 = (float)((b->col >> 8) & 0xFFu),
              b1 = (float)((b->col >> 16) & 0xFFu), a1 = (float)((b->col >> 24) & 0xFFu);
        float r2 = (float)(c->col & 0xFFu), g2 = (float)((c->col >> 8) & 0xFFu),
              b2 = (float)((c->col >> 16) & 0xFFu), a2 = (float)((c->col >> 24) & 0xFFu);

        for (int py = minY; py <= maxY; py++) {
            float fy = (float)py + 0.5f;
            float fx = (float)minX + 0.5f;
            float e0 = dx12 * (fy - y1) - dy12 * (fx - x1);
            float e1 = dx20 * (fy - y2) - dy20 * (fx - x2);
            float e2 = dx01 * (fy - y0) - dy01 * (fx - x0);
            uint32_t *row = pixels + (size_t)py * (size_t)bufW;
            for (int px = minX; px <= maxX; px++) {
                if (e0 >= 0.0f && e1 >= 0.0f && e2 >= 0.0f) {
                    float w0 = e0 * invArea;
                    float w1 = e1 * invArea;
                    float w2 = 1.0f - w0 - w1;
                    uint32_t rr, gg, bb, aa;
                    if (flatColor) {
                        rr = a->col & 0xFFu;
                        gg = (a->col >> 8) & 0xFFu;
                        bb = (a->col >> 16) & 0xFFu;
                        aa = (a->col >> 24) & 0xFFu;
                    } else {
                        rr = (uint32_t)fminf(fmaxf(w0 * r0 + w1 * r1 + w2 * r2, 0.0f), 255.0f);
                        gg = (uint32_t)fminf(fmaxf(w0 * g0 + w1 * g1 + w2 * g2, 0.0f), 255.0f);
                        bb = (uint32_t)fminf(fmaxf(w0 * b0 + w1 * b1 + w2 * b2, 0.0f), 255.0f);
                        aa = (uint32_t)fminf(fmaxf(w0 * a0 + w1 * a1 + w2 * a2, 0.0f), 255.0f);
                    }
                    if (hasTex && aa > 0u) {
                        float u = w0 * a->uv.x + w1 * b->uv.x + w2 * c->uv.x;
                        float v = w0 * a->uv.y + w1 * b->uv.y + w2 * c->uv.y;
                        uint32_t ta = sampleAtlas(u, v);
                        aa = (aa * ta + 127u) / 255u;
                    }
                    blendPixel(row + px, rr, gg, bb, aa);
                }
                e0 -= dy12;
                e1 -= dy20;
                e2 -= dy01;
            }
        }
    }

    void endFrameToLayer(CALayer *targetLayer) {
        if (!ctx || !bitmapCtx || !pixels || !targetLayer) return;
        ImGui::SetCurrentContext(ctx);
        ImGui::Render();
        ImDrawData *drawData = ImGui::GetDrawData();
        if (!drawData || drawData->TotalVtxCount == 0) {
            targetLayer.contents = nil;
            return;
        }

        memset(pixels, 0, (size_t)bufW * (size_t)bufH * sizeof(uint32_t));
        ImVec2 clipOff = drawData->DisplayPos;

        for (int n = 0; n < drawData->CmdListsCount; n++) {
            const ImDrawList *cmdList = drawData->CmdLists[n];
            const ImDrawVert *vtxBuf = cmdList->VtxBuffer.Data;
            const ImDrawIdx *idxBuf = cmdList->IdxBuffer.Data;

            for (int cmdIdx = 0; cmdIdx < cmdList->CmdBuffer.Size; cmdIdx++) {
                const ImDrawCmd &pcmd = cmdList->CmdBuffer[cmdIdx];
                if (pcmd.UserCallback) {
                    pcmd.UserCallback(cmdList, &pcmd);
                    continue;
                }
                int clipMinX = (int)floorf((pcmd.ClipRect.x - clipOff.x) * scale);
                int clipMinY = (int)floorf((pcmd.ClipRect.y - clipOff.y) * scale);
                int clipMaxX = (int)ceilf((pcmd.ClipRect.z - clipOff.x) * scale) - 1;
                int clipMaxY = (int)ceilf((pcmd.ClipRect.w - clipOff.y) * scale) - 1;
                if (clipMinX < 0) clipMinX = 0;
                if (clipMinY < 0) clipMinY = 0;
                if (clipMaxX >= bufW) clipMaxX = bufW - 1;
                if (clipMaxY >= bufH) clipMaxY = bufH - 1;
                if (clipMinX > clipMaxX || clipMinY > clipMaxY) continue;

                bool hasTex = (pcmd.GetTexID() != (ImTextureID)0);
                unsigned int elemCount = pcmd.ElemCount;
                unsigned int idxOff = pcmd.IdxOffset;
                unsigned int vtxOff = pcmd.VtxOffset;
                for (unsigned int i = 0; i + 2 < elemCount; i += 3) {
                    const ImDrawVert &v0 = vtxBuf[vtxOff + idxBuf[idxOff + i]];
                    const ImDrawVert &v1 = vtxBuf[vtxOff + idxBuf[idxOff + i + 1]];
                    const ImDrawVert &v2 = vtxBuf[vtxOff + idxBuf[idxOff + i + 2]];
                    rasterizeTriangle(v0, v1, v2, clipMinX, clipMinY, clipMaxX, clipMaxY, hasTex);
                }
            }
        }

        CGImageRef img = CGBitmapContextCreateImage(bitmapCtx);
        if (img) {
            targetLayer.contentsScale = scale;
            targetLayer.contents = (__bridge id)img;
            CGImageRelease(img);
        }
    }
};
