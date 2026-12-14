#ifndef LTCGI_STRUCTS_INCLUDED
#define LTCGI_STRUCTS_INCLUDED

// Field layout of the b8fa9c3 callback payload.
struct ltcgi_flags
{
    bool doublesided;
    bool diffFromLm;
    bool specular;
    bool diffuse;
    uint colormode;
    uint texindex;
    uint lmch;
    uint lmidx;
    bool cylinder;
    uint alBand;
    uint alDelay;
    bool lmdOnly;
};

struct ltcgi_input
{
    uint i;
    float3 Lw[4];
    bool isTri;
    float4 uvStart;
    float4 uvEnd;
    float3 rawColor;
    float3 screenNormal;
    ltcgi_flags flags;
};

struct ltcgi_output
{
    ltcgi_input input;
    float intensity;
    float3 color;
};

#endif
