/// Shared scene-setup functions for the Thermion Dart examples.
///
/// Each example contributes a top-level `setup<Name>` function with the
/// [ExampleSetup] signature. The function sets up a scene on a ready
/// [ThermionViewer] (camera, lights, geometry, materials) but performs NO
/// platform-specific work -- no `dart:io`, no `capture()`, no render loop. That
/// makes each setup reusable from both the headless CLI runner (which captures a
/// PNG) and the web gallery (which renders live to a canvas).
library;

export 'src/registry.dart';
export 'src/bone_animation.dart';
export 'src/camera_basics.dart';
export 'src/custom_geometry.dart';
export 'src/game_effects_shared.dart';
export 'src/game_effects_hit_flash.dart';
export 'src/game_effects_hologram.dart';
export 'src/game_effects_force_field.dart';
export 'src/game_effects_dissolve_burn.dart';
export 'src/game_effects_water.dart';
export 'src/game_effects_smoke.dart';
export 'src/game_effects_fire.dart';
export 'src/game_effects_lava.dart';
export 'src/game_effects_shockwave.dart';
export 'src/game_effects_shore_waves.dart';
export 'src/game_effects_wetness.dart';
export 'src/game_effects_crystal_ice.dart';
export 'src/game_effects_snow_accumulation.dart';
export 'src/game_effects_damage_decals.dart';
export 'src/game_effects_portal_rift.dart';
export 'src/game_effects_electricity.dart';
export 'src/game_effects_invisibility_cloak.dart';
export 'src/game_effects_energy_weapon.dart';
export 'src/game_effects_thruster.dart';
export 'src/game_effects_cryogenic_blast.dart';
export 'src/game_effects_black_hole.dart';
export 'src/game_effects_teleportation.dart';
export 'src/game_effects_meteor_impact.dart';
export 'src/game_effects_corrosive_acid.dart';
export 'src/game_effects_rain_glass.dart';
export 'src/game_effects_fog_light_shafts.dart';
export 'src/game_effects_storm.dart';
export 'src/game_effects_cloth.dart';
export 'src/game_effects_hair_fur.dart';
export 'src/game_effects_cosmic.dart';
export 'src/game_effects_iridescence.dart';
export 'src/game_effects_interior_mapping.dart';
export 'src/game_effects_subsurface.dart';
export 'src/game_effects_car_paint.dart';
export 'src/game_effects_underwater_caustics.dart';
export 'src/game_effects_ferrofluid.dart';
export 'src/game_effects_environment.dart';
export 'src/game_effects_windblown_grass.dart';
export 'src/game_effects_stained_glass.dart';
export 'src/game_effects_night.dart';
export 'src/game_effects_graphic.dart';
export 'src/game_effects_magic.dart';
export 'src/game_effects_interactive_snow.dart';
export 'src/game_effects_showcase.dart';
export 'src/showcase_performance.dart';
export 'src/gltf_animation.dart';
export 'src/gizmo_basics.dart';
export 'src/headless_capture.dart';
export 'src/highlight_effects.dart';
export 'src/input_handlers.dart';
export 'src/instancing.dart';
export 'src/interior_mapping_glass.dart';
export 'src/lighting_setup.dart';
export 'src/load_gltf.dart';
export 'src/materials_pbr.dart';
export 'src/morph_targets.dart';
export 'src/parallax.dart';
export 'src/picking.dart';
export 'src/post_processing.dart';
export 'src/render_targets.dart';
export 'src/shadows.dart';
export 'src/skybox_and_background.dart';
export 'src/texture_from_scratch.dart';
export 'src/transforms_and_hierarchy.dart';
export 'src/wireframe_and_flat_shading.dart';
export 'src/geometry_primitives.dart';
