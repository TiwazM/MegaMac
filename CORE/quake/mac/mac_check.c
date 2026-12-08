/* MegaMac Quake: the structure offsets the assembly files carry as numbers (they were
 * written against another compiler), checked by GCC at every build. */
#include "quakedef.h"
#include "r_local.h"
#include "d_local.h"
#define AT(t, m, n)	typedef char chk_##t##_##n[(offsetof (t, m) == (n)) ? 1 : -1]
#define SZ(t, n)	typedef char chksz_##t[(sizeof (t) == (n)) ? 1 : -1]
AT (finalvert_t, flags, 24); SZ (finalvert_t, 32);
AT (refdef_t, aliasvrect.x, 20); AT (refdef_t, aliasvrect.y, 24);
AT (refdef_t, aliasvrectright, 48); AT (refdef_t, aliasvrectbottom, 52);
AT (refdef_t, fvrectx_adj, 68); AT (refdef_t, fvrecty_adj, 72);
AT (refdef_t, vrect_x_adj_shift20, 76); AT (refdef_t, vrectright_adj_shift20, 80);
AT (refdef_t, fvrectright_adj, 84); AT (refdef_t, fvrectbottom_adj, 88);
AT (stvert_t, s, 4); AT (stvert_t, t, 8); SZ (stvert_t, 12);
AT (trivertx_t, lightnormalindex, 3); SZ (trivertx_t, 4); SZ (auxvert_t, 12);
AT (mnode_t, visframe, 4); AT (mnode_t, minmaxs, 8); AT (mnode_t, plane, 24); AT (mnode_t, children, 28);
AT (mnode_t, firstsurface, 36); AT (mnode_t, numsurfaces, 38);
AT (mleaf_t, efrags, 28); AT (mleaf_t, firstmarksurface, 32); AT (mleaf_t, nummarksurfaces, 36); AT (mleaf_t, key, 40);
AT (mplane_t, dist, 12); AT (mplane_t, type, 16);
AT (clipplane_t, dist, 12); AT (clipplane_t, next, 16); AT (clipplane_t, leftedge, 20); AT (clipplane_t, rightedge, 21); SZ (clipplane_t, 24);
AT (msurface_t, visframe, 0); AT (msurface_t, dlightbits, 8); AT (msurface_t, plane, 12); AT (msurface_t, flags, 16);
AT (msurface_t, firstedge, 20); AT (msurface_t, numedges, 24); AT (msurface_t, texturemins, 44); AT (msurface_t, extents, 48);
AT (msurface_t, texinfo, 52); SZ (msurface_t, 64);
AT (client_state_t, worldmodel, 2692);
AT (model_t, surfaces, 180); AT (model_t, edges, 156); AT (model_t, surfedges, 188);
AT (edge_t, u_step, 4); AT (edge_t, prev, 16); AT (edge_t, next, 8); AT (edge_t, surfs, 12); AT (edge_t, nextremove, 20);
AT (edge_t, nearzi, 24); AT (edge_t, owner, 28); SZ (edge_t, 48);
AT (surf_t, prev, 4); AT (surf_t, spans, 14); AT (surf_t, key, 8); AT (surf_t, last_u, 10); AT (surf_t, spanstate, 12);
AT (surf_t, flags, 16); AT (surf_t, data, 20); AT (surf_t, entity, 24); AT (surf_t, nearzi, 28); AT (surf_t, insubmodel, 13);
AT (surf_t, d_ziorigin, 32); AT (surf_t, d_zistepu, 36); AT (surf_t, d_zistepv, 40); AT (espan_t, v, 2); AT (espan_t, count, 4); AT (espan_t, next, 6); SZ (espan_t, 8); SZ (surf_t, 80);

AT (medge_t, cachededgeoffset, 4); AT (entity_t, model, 132);
AT (dlight_t, radius, 12); AT (dlight_t, minlight, 24); SZ (dlight_t, 32);
AT (drawsurf_t, surf, 8); AT (viddef_t, colormap, 4); AT (viddef_t, colormap16, 8);
