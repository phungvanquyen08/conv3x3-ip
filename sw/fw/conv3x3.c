#include "conv3x3.h"
#include <string.h>

enum { CTRL=0, STATUS=4, SHIFT=8, BIAS=12, WEIGHTS=16, CYCLES=28,
       ID=32, CAP=36, IMAGE=0x100, RESULT=0x200, HWC=0x300 };
#define TRY(operation) do { int rc_ = (operation); if (rc_ != CONV_OK) return rc_; } while (0)

static int valid(const conv_device *d)
{
    return d && d->read32 && d->write32 && !(d->base & 3u) &&
           d->base <= UINTPTR_MAX - (CONV_WINDOW_BYTES-1u);
}
static int rd(const conv_device *d, unsigned off, uint32_t *value)
{
    return d->read32(d->context,d->base+off,value) ? CONV_IO : CONV_OK;
}
static int wr(const conv_device *d, unsigned off, uint32_t value)
{
    return d->write32(d->context,d->base+off,value) ? CONV_IO : CONV_OK;
}
static int idle(const conv_device *d)
{
    uint32_t state;
    TRY(rd(d,STATUS,&state));
    return (state & 1u) ? CONV_BUSY : CONV_OK;
}
static uint32_t pack(const int8_t *src, unsigned count)
{
    uint32_t word=0;
    for (unsigned i=0; i<count; ++i) word |= (uint32_t)(uint8_t)src[i] << (8*i);
    return word;
}
int conv_probe(const conv_device *d, unsigned *lanes)
{
    uint32_t id,cap;
    if (!valid(d) || !lanes) return CONV_INVALID;
    TRY(rd(d,ID,&id));
    if (id!=UINT32_C(0x43335831)) return CONV_ID_ERROR;
    TRY(rd(d,CAP,&cap));
    if (cap!=1 && cap!=4) return CONV_UNSUPPORTED;
    *lanes=cap;
    return CONV_OK;
}
int conv_load_frame(const conv_device *d, const int8_t image[256])
{
    if (!valid(d) || !image) return CONV_INVALID;
    TRY(idle(d));
    for (unsigned i=0; i<256; i+=4) TRY(wr(d,IMAGE+i,pack(image+i,4)));
    return CONV_OK;
}
int conv_abort(const conv_device *d)
{
    uint32_t state;
    if (!valid(d)) return CONV_INVALID;
    TRY(wr(d,CTRL,4));
    TRY(rd(d,STATUS,&state));
    return state==0 ? CONV_OK : CONV_BUSY;
}
static int configure(const conv_device *d, unsigned k, const int8_t *w, int32_t bias, unsigned shift)
{
    unsigned bank=64*k;
    TRY(wr(d,bank+SHIFT,shift));
    TRY(wr(d,bank+BIAS,(uint32_t)bias));
    TRY(wr(d,bank+WEIGHTS,pack(w,4)));
    TRY(wr(d,bank+WEIGHTS+4,pack(w+4,4)));
    return wr(d,bank+WEIGHTS+8,pack(w+8,1));
}
/* One hardware invocation. No caller-visible partial results on a bus error. */
static int execute(const conv_device *d, unsigned cmd, uint8_t *out, uint32_t *cycles, unsigned limit)
{
    uint32_t state=0, word, elapsed=0;
    const unsigned bytes=cmd==1 ? 49 : 196;
    const unsigned offset=cmd==1 ? RESULT : HWC;
    uint8_t scratch[196];
    TRY(wr(d,CTRL,cmd));
    for (unsigned i=0; i<limit; ++i) {
        TRY(rd(d,STATUS,&state));
        if (state==2) break;
        if (state!=1) return CONV_RESET;
    }
    if (state!=2) return CONV_TIMEOUT;
    for (unsigned i=0; i<bytes; i+=4) {
        TRY(rd(d,offset+i,&word));
        for (unsigned b=0;b<4 && i+b<bytes;b++) scratch[i+b]=(uint8_t)(word>>(8*b));
    }
    if (cycles) TRY(rd(d,CYCLES,&elapsed));
    TRY(rd(d,STATUS,&state));
    if (state!=2u) return CONV_RESET;
    memcpy(out,scratch,bytes);
    if (cycles) *cycles=elapsed;
    return CONV_OK;
}
int conv_filter(const conv_device *d, const int8_t weights[9], int32_t bias,
                unsigned shift, uint8_t output[49], uint32_t *cycles, unsigned poll_limit)
{
    if (!valid(d) || !weights || !output || shift>31 || !poll_limit) return CONV_INVALID;
    TRY(idle(d));
    TRY(configure(d,0,weights,bias,shift));
    return execute(d,1,output,cycles,poll_limit);
}
int conv_four_reuse(const conv_device *d, uint8_t output[196], uint32_t *cycles, unsigned poll_limit)
{
    uint32_t cap;
    if (!valid(d) || !output || !poll_limit) return CONV_INVALID;
    TRY(rd(d,CAP,&cap));
    if (cap!=4) return CONV_UNSUPPORTED;
    TRY(idle(d));
    return execute(d,3,output,cycles,poll_limit);
}
int conv_four(const conv_device *d, const int8_t weights[36], const int32_t bias[4],
              const uint8_t shifts[4], uint8_t output[196], uint32_t *cycles, unsigned poll_limit)
{
    uint32_t lanes;
    if (!valid(d) || !weights || !bias || !shifts || !output || !poll_limit) return CONV_INVALID;
    for (unsigned k=0;k<4;k++) if (shifts[k]>31) return CONV_INVALID;
    TRY(rd(d,CAP,&lanes));
    if (lanes==1) {
        uint8_t plane[49], temporary[196];
        uint32_t total=0, ticks=0;
        for (unsigned k=0;k<4;k++) {
            TRY(conv_filter(d,weights+9*k,bias[k],shifts[k],plane,
                            cycles ? &ticks : NULL,poll_limit));
            if (cycles) total+=ticks;
            for (unsigned i=0;i<49;i++) temporary[4*i+k]=plane[i];
        }
        memcpy(output,temporary,196);
        if (cycles) *cycles=total;
        return CONV_OK;
    }
    if (lanes!=4) return CONV_UNSUPPORTED;
    TRY(idle(d));
    for (unsigned k=0;k<4;k++) TRY(configure(d,k,weights+9*k,bias[k],shifts[k]));
    return execute(d,3,output,cycles,poll_limit);
}
