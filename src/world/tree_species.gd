class_name TreeSpecies
extends Resource
## One kind of tree, made by tools/make_trees.gd: a detailed mesh for near (LOD0), a light one for the
## middle distance (LOD1), both with a bark surface (0) and a leaf-card surface (1), built REF_HEIGHT tall
## (instances scale them to their own height). Far away every species is a card from the impostor atlas.

const REF_HEIGHT := 18.0

@export var id := ""
@export var lod0: ArrayMesh
@export var lod1: ArrayMesh
@export var leaves := "broadleaf"   ## the leaf card: broadleaf | conifer
@export var atlas_cell := 0
