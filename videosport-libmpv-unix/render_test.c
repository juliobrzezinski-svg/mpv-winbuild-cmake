/* videoSport: smoke test of a built libmpv with the OpenGL render API (what the app uses on Linux and macOS,
 * src/videosport/video/gl_render.py). Creates an offscreen OpenGL context (Linux: EGL surfaceless, e.g. Mesa
 * llvmpipe on a CI runner; macOS: CGL 3.2+ core profile), plays a generated test pattern with vo=libmpv, renders
 * frames into an FBO and checks that the pixels are not empty. Prints mpv/FFmpeg versions and the hwdec in use.
 *
 * Build:  Linux  cc render_test.c -I<pkg>/include -L<pkg>/lib -lmpv -lEGL -o render_test
 *         macOS  cc render_test.c -I<pkg>/include -L<pkg>/lib -lmpv -framework OpenGL -o render_test
 * Run:    render_test [seconds]   (exit 0 = frames rendered and not empty)
 */
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include <mpv/client.h>
#include <mpv/render_gl.h>

#define W 320
#define H 180

#if defined(__APPLE__)
#define GL_SILENCE_DEPRECATION
#include <OpenGL/OpenGL.h>
#include <OpenGL/gl3.h>
#include <dlfcn.h>

static void *get_proc(void *ctx, const char *name)
{
    (void)ctx;
    return dlsym(RTLD_DEFAULT, name);
}

static int make_context(void)
{
    CGLPixelFormatAttribute attrs[] = {
        kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_3_2_Core,
        kCGLPFAAllowOfflineRenderers, (CGLPixelFormatAttribute)0,
    };
    CGLPixelFormatObj pix = NULL;
    GLint n = 0;
    CGLContextObj ctx = NULL;
    if (CGLChoosePixelFormat(attrs, &pix, &n) != kCGLNoError || !pix) {
        fprintf(stderr, "CGLChoosePixelFormat failed\n");
        return -1;
    }
    if (CGLCreateContext(pix, NULL, &ctx) != kCGLNoError || CGLSetCurrentContext(ctx) != kCGLNoError) {
        fprintf(stderr, "CGL context failed\n");
        return -1;
    }
    return 0;
}

#define GLF(name) name
#else /* Linux: EGL, GL entry points through eglGetProcAddress (no libGL link) */
#include <EGL/egl.h>
#include <EGL/eglext.h>

typedef unsigned int GLenum, GLuint, GLbitfield;
typedef int GLint, GLsizei;
typedef unsigned char GLubyte;
#define GL_TEXTURE_2D 0x0DE1
#define GL_RGBA 0x1908
#define GL_RGBA8 0x8058
#define GL_UNSIGNED_BYTE 0x1401
#define GL_FRAMEBUFFER 0x8D40
#define GL_COLOR_ATTACHMENT0 0x8CE0
#define GL_FRAMEBUFFER_COMPLETE 0x8CD5
#define GL_TEXTURE_MIN_FILTER 0x2801
#define GL_LINEAR 0x2601
#define GL_VERSION 0x1F02
#define GL_RENDERER 0x1F01

static void (*p_glGenTextures)(GLsizei, GLuint *);
static void (*p_glBindTexture)(GLenum, GLuint);
static void (*p_glTexImage2D)(GLenum, GLint, GLint, GLsizei, GLsizei, GLint, GLenum, GLenum, const void *);
static void (*p_glTexParameteri)(GLenum, GLenum, GLint);
static void (*p_glGenFramebuffers)(GLsizei, GLuint *);
static void (*p_glBindFramebuffer)(GLenum, GLuint);
static void (*p_glFramebufferTexture2D)(GLenum, GLenum, GLenum, GLuint, GLint);
static GLenum (*p_glCheckFramebufferStatus)(GLenum);
static void (*p_glReadPixels)(GLint, GLint, GLsizei, GLsizei, GLenum, GLenum, void *);
static void (*p_glFinish)(void);
static const GLubyte *(*p_glGetString)(GLenum);
#define GLF(name) p_##name

static void *get_proc(void *ctx, const char *name)
{
    (void)ctx;
    return (void *)eglGetProcAddress(name);
}

static int make_context(void)
{
    PFNEGLGETPLATFORMDISPLAYEXTPROC get_platform_display =
        (PFNEGLGETPLATFORMDISPLAYEXTPROC)eglGetProcAddress("eglGetPlatformDisplayEXT");
    EGLDisplay dpy = EGL_NO_DISPLAY;
    if (get_platform_display)
        dpy = get_platform_display(EGL_PLATFORM_SURFACELESS_MESA, EGL_DEFAULT_DISPLAY, NULL);
    if (dpy == EGL_NO_DISPLAY)
        dpy = eglGetDisplay(EGL_DEFAULT_DISPLAY);
    EGLint major = 0, minor = 0;
    if (dpy == EGL_NO_DISPLAY || !eglInitialize(dpy, &major, &minor)) {
        fprintf(stderr, "EGL initialisation failed\n");
        return -1;
    }
    if (!eglBindAPI(EGL_OPENGL_API)) {
        fprintf(stderr, "eglBindAPI(EGL_OPENGL_API) failed\n");
        return -1;
    }
    EGLint cfg_attrs[] = {EGL_SURFACE_TYPE, 0, EGL_RENDERABLE_TYPE, EGL_OPENGL_BIT, EGL_NONE};
    EGLConfig cfg;
    EGLint n = 0;
    if (!eglChooseConfig(dpy, cfg_attrs, &cfg, 1, &n) || n < 1) {
        cfg_attrs[1] = EGL_PBUFFER_BIT;
        if (!eglChooseConfig(dpy, cfg_attrs, &cfg, 1, &n) || n < 1) {
            fprintf(stderr, "no EGL config\n");
            return -1;
        }
    }
    EGLint ctx_attrs[] = {EGL_CONTEXT_MAJOR_VERSION, 3, EGL_CONTEXT_MINOR_VERSION, 2,
                          EGL_CONTEXT_OPENGL_PROFILE_MASK, EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT, EGL_NONE};
    EGLContext ctx = eglCreateContext(dpy, cfg, EGL_NO_CONTEXT, ctx_attrs);
    if (ctx == EGL_NO_CONTEXT || !eglMakeCurrent(dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, ctx)) {
        fprintf(stderr, "EGL context failed (0x%x)\n", eglGetError());
        return -1;
    }
#define LOAD(f) if (!(p_##f = get_proc(NULL, #f))) { fprintf(stderr, "missing %s\n", #f); return -1; }
    LOAD(glGenTextures) LOAD(glBindTexture) LOAD(glTexImage2D) LOAD(glTexParameteri) LOAD(glGenFramebuffers)
    LOAD(glBindFramebuffer) LOAD(glFramebufferTexture2D) LOAD(glCheckFramebufferStatus) LOAD(glReadPixels)
    LOAD(glFinish) LOAD(glGetString)
    return 0;
}
#endif

static atomic_int update_pending;

static void on_update(void *ctx)
{
    (void)ctx;
    atomic_store(&update_pending, 1);
}

static double now(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec / 1e9;
}

static void print_property(mpv_handle *mpv, const char *name)
{
    char *value = mpv_get_property_string(mpv, name);
    printf("%s: %s\n", name, value ? value : "(none)");
    mpv_free(value);
}

int main(int argc, char **argv)
{
    double seconds = argc > 1 ? atof(argv[1]) : 20.0;
    printf("libmpv client API %lu.%lu\n", mpv_client_api_version() >> 16, mpv_client_api_version() & 0xffff);
    if (make_context() < 0)
        return 2;
    printf("GL_VERSION: %s\nGL_RENDERER: %s\n", (const char *)GLF(glGetString)(GL_VERSION),
           (const char *)GLF(glGetString)(GL_RENDERER));

    GLuint tex = 0, fbo = 0;
    GLF(glGenTextures)(1, &tex);
    GLF(glBindTexture)(GL_TEXTURE_2D, tex);
    GLF(glTexParameteri)(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    GLF(glTexImage2D)(GL_TEXTURE_2D, 0, GL_RGBA8, W, H, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
    GLF(glGenFramebuffers)(1, &fbo);
    GLF(glBindFramebuffer)(GL_FRAMEBUFFER, fbo);
    GLF(glFramebufferTexture2D)(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tex, 0);
    if (GLF(glCheckFramebufferStatus)(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) {
        fprintf(stderr, "FBO incomplete\n");
        return 2;
    }

    mpv_handle *mpv = mpv_create();
    if (!mpv)
        return 3;
    mpv_set_option_string(mpv, "vo", "libmpv");
    mpv_set_option_string(mpv, "ao", "null");
    mpv_set_option_string(mpv, "hwdec", "auto-safe");
    mpv_set_option_string(mpv, "terminal", "yes");
    mpv_set_option_string(mpv, "msg-level", "all=warn,vo=v,vd=v");
    mpv_set_option_string(mpv, "loop-file", "inf");
    if (mpv_initialize(mpv) < 0) {
        fprintf(stderr, "mpv_initialize failed\n");
        return 3;
    }
    print_property(mpv, "mpv-version");
    print_property(mpv, "ffmpeg-version");

    mpv_opengl_init_params gl_init = {.get_proc_address = get_proc};
    int adv = 0;
    mpv_render_param params[] = {
        {MPV_RENDER_PARAM_API_TYPE, MPV_RENDER_API_TYPE_OPENGL},
        {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &gl_init},
        {MPV_RENDER_PARAM_ADVANCED_CONTROL, &adv},
        {0},
    };
    mpv_render_context *rctx = NULL;
    int err = mpv_render_context_create(&rctx, mpv, params);
    if (err < 0) {
        fprintf(stderr, "mpv_render_context_create: %s\n", mpv_error_string(err));
        return 4;
    }
    mpv_render_context_set_update_callback(rctx, on_update, NULL);

    const char *cmd[] = {"loadfile", "av://lavfi:testsrc2=size=320x180:rate=25", NULL};
    if ((err = mpv_command(mpv, cmd)) < 0) {
        fprintf(stderr, "loadfile: %s\n", mpv_error_string(err));
        return 5;
    }

    int frames = 0, lit = 0;
    long last_mean = 0;
    double end = now() + seconds;
    static uint8_t pixels[W * H * 4];
    while (now() < end && !(frames >= 10 && lit)) {
        mpv_event *ev = mpv_wait_event(mpv, 0.01);
        if (ev->event_id == MPV_EVENT_END_FILE) {
            mpv_event_end_file *ef = ev->data;
            if (ef->reason == MPV_END_FILE_REASON_ERROR) {
                fprintf(stderr, "playback error: %s\n", mpv_error_string(ef->error));
                return 5;
            }
        }
        if (!atomic_exchange(&update_pending, 0))
            continue;
        if (!(mpv_render_context_update(rctx) & MPV_RENDER_UPDATE_FRAME))
            continue;
        mpv_opengl_fbo target = {.fbo = (int)fbo, .w = W, .h = H};
        int flip = 1;
        mpv_render_param rp[] = {
            {MPV_RENDER_PARAM_OPENGL_FBO, &target},
            {MPV_RENDER_PARAM_FLIP_Y, &flip},
            {0},
        };
        if ((err = mpv_render_context_render(rctx, rp)) < 0) {
            fprintf(stderr, "render: %s\n", mpv_error_string(err));
            return 6;
        }
        frames++;
        GLF(glFinish)();
        GLF(glBindFramebuffer)(GL_FRAMEBUFFER, fbo);  /* mpv may leave another framebuffer bound */
        GLF(glReadPixels)(0, 0, W, H, GL_RGBA, GL_UNSIGNED_BYTE, pixels);
        long sum = 0;
        for (int i = 0; i < W * H * 4; i += 4)
            sum += pixels[i] + pixels[i + 1] + pixels[i + 2];
        last_mean = sum / (W * H);
        if (last_mean > 30)
            lit = 1;
    }
    print_property(mpv, "hwdec-current");
    print_property(mpv, "current-vo");
    printf("frames rendered: %d, non-empty: %s (mean R+G+B of the last frame: %ld)\n", frames, lit ? "yes" : "no", last_mean);
    mpv_render_context_free(rctx);
    mpv_terminate_destroy(mpv);
    if (frames >= 10 && lit) {
        printf("RENDER TEST PASSED\n");
        return 0;
    }
    printf("RENDER TEST FAILED\n");
    return 7;
}
