// wp_fractional_scale_manager_v1：每个表面都告诉客户端首选缩放（120 = 1.0）。
#include <QtCore/QHash>
#include <QtWaylandCompositor/QWaylandCompositor>
#include "qwayland-server-fractional-scale-v1.h"

namespace {
uint32_t g_scale = 120;
class FractionalScale;
QHash<wl_resource *, FractionalScale *> g_bound;

class FractionalScale : public QtWaylandServer::wp_fractional_scale_v1
{
public:
    FractionalScale(wl_client *client, uint32_t id, int version, wl_resource *surface)
        : QtWaylandServer::wp_fractional_scale_v1(client, id, version)
        , m_surface(surface)
    {
        m_hook.owner = this;
        if (m_surface) {
            g_bound.insert(m_surface, this);
            m_hook.listener.notify = onSurfaceDestroy;
            wl_resource_add_destroy_listener(m_surface, &m_hook.listener);
        }
        send_preferred_scale(g_scale);
    }
    ~FractionalScale() override
    {
        detachSurface();
    }
protected:
    void wp_fractional_scale_v1_destroy(Resource *r) override { wl_resource_destroy(r->handle); }
    void wp_fractional_scale_v1_destroy_resource(Resource *) override { delete this; }
private:
    struct SurfaceHook {
        wl_listener listener{};
        FractionalScale *owner = nullptr;
    };
    void detachSurface()
    {
        if (m_surface) {
            wl_list_remove(&m_hook.listener.link);
            if (g_bound.value(m_surface) == this)
                g_bound.remove(m_surface);
            m_surface = nullptr;
        }
    }
    static void onSurfaceDestroy(wl_listener *listener, void *)
    {
        auto *hook = reinterpret_cast<SurfaceHook *>(listener);
        auto *self = hook->owner;
        if (!self)
            return;
        if (self->m_surface && g_bound.value(self->m_surface) == self)
            g_bound.remove(self->m_surface);
        self->m_surface = nullptr;
    }
    wl_resource *m_surface = nullptr;
    SurfaceHook m_hook;
};

class Manager : public QtWaylandServer::wp_fractional_scale_manager_v1
{
public:
    explicit Manager(wl_display *d) : QtWaylandServer::wp_fractional_scale_manager_v1(d, 1) {}
protected:
    void wp_fractional_scale_manager_v1_destroy(Resource *r) override { wl_resource_destroy(r->handle); }
    void wp_fractional_scale_manager_v1_get_fractional_scale(Resource *r, uint32_t id, wl_resource *surface) override
    {
        if (surface && g_bound.contains(surface)) {
            wl_resource_post_error(r->handle, error_fractional_scale_exists,
                                   "the surface already has a fractional_scale object associated");
            return;
        }
        new FractionalScale(r->client(), id, r->version(), surface);
    }
};
Manager *g_manager = nullptr;
}

extern "C" int lumen_fractional_scale_init(void *compositor, unsigned scale120)
{
    auto *c = static_cast<QWaylandCompositor *>(compositor);
    if (!c || !c->display() || g_manager)
        return 0;
    g_scale = scale120 ? scale120 : 120;
    g_manager = new Manager(c->display());
    return 1;
}
