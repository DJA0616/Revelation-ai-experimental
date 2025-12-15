/*
--------------------------------------------------------------------------------

	Revelation Shaders

	Copyright (C) 2024 HaringPro
	Apache License 2.0

	Pass: Lens flare and glare effects
	
	Based on: https://www.shadertoy.com/view/MdGSWy

--------------------------------------------------------------------------------
*/

#if defined LENS_GLARE || defined LENS_FLARE

#include "/lib/atmosphere/Common.glsl"

#define ORB_FLARE_COUNT 6.0
#define DISTORTION_BARREL 1.0

// Color saturation adjustment
vec3 AdjustSaturation(vec3 color, float saturation) {
	float luma = dot(color, vec3(0.299, 0.587, 0.114));
	return mix(vec3(luma), color, saturation);
}

// Check if sun is occluded by geometry
float GetSunOcclusion(vec2 sunScreenPos) {
	if (clamp(sunScreenPos, vec2(0.0), vec2(1.0)) != sunScreenPos) return 0.0;
	
	// Sample depth at sun position and nearby area for softer occlusion
	float sunDepth = texture(depthtex1, sunScreenPos).x;
	
	// Allow some tolerance for sky/far pixels
	return step(0.999, sunDepth);
}

vec2 GetDistortionOffset(vec2 uv, vec2 pxoffset) {
	vec2 toCenter = uv.xy;
	vec3 prep = normalize(vec3(toCenter.y, -toCenter.x, 0.0));

	float angle = length(toCenter.xy) * 2.221 * DISTORTION_BARREL;
	vec3 oldOffset = vec3(pxoffset, 0.0);

	vec3 rotated = oldOffset * cos(angle) + cross(prep, oldOffset) * sin(angle) + prep * dot(prep, oldOffset) * (1.0 - cos(angle));

	return rotated.xy;
}

vec3 LensFlare_Flare(vec2 uv, vec2 pos, float dist, float chromaOffset, float size, float rainbowMult) {
	pos = GetDistortionOffset(uv, pos);
	
	// Scale chromatic offset by rainbow intensity
	chromaOffset *= rainbowMult;

	float r = max(0.01 - pow(length(uv + (dist - chromaOffset) * pos), 2.4) * (1.0 / (size * 2.0)), 0.0) * 0.85;
	float g = max(0.01 - pow(length(uv +  dist                 * pos), 2.4) * (1.0 / (size * 2.0)), 0.0) * 1.0;
	float b = max(0.01 - pow(length(uv + (dist + chromaOffset) * pos), 2.4) * (1.0 / (size * 2.0)), 0.0) * 1.5;

	return vec3(r, g, b);
}

vec3 LensFlare_Orb(vec2 uv, vec2 pos, float dist, float size, float rainbowMult) {
	vec3 c = vec3(0.0);

	for (float i = 0.0; i < ORB_FLARE_COUNT; i++) {
		float j = i + 1.0;
		float offset = j / (j + 0.1);
		float colOffset = j / ORB_FLARE_COUNT * 0.5;

		float ss = size / (j + 1.0);

		c += LensFlare_Flare(uv, pos, dist + offset, ss * 2.0, ss, rainbowMult) * vec3(1.0 - colOffset, 1.0, 0.5 + colOffset) * j;
	}

	c += LensFlare_Flare(uv, pos, dist + 0.8, 0.05, 3.0 * size, rainbowMult) * 0.5;

	return c;
}

vec3 LensFlare_Ring(vec2 uv, vec2 pos, float dist, float chromaOffset, float blur, float rainbowMult) {
	vec2 uvd = uv * length(uv);
	
	// Scale chromatic offset by rainbow intensity
	chromaOffset *= rainbowMult;

	float r = max(1.0 / (1.0 + 250.0 * pow(length(uvd + (dist - chromaOffset) * pos), blur)), 0.0) * 0.8;
	float g = max(1.0 / (1.0 + 250.0 * pow(length(uvd +  dist                 * pos), blur)), 0.0) * 1.0;
	float b = max(1.0 / (1.0 + 250.0 * pow(length(uvd + (dist + chromaOffset) * pos), blur)), 0.0) * 1.5;

	return vec3(r, g, b);
}

vec3 CalculateLensFlare(vec2 screenCoord) {
	vec3 lensFlare = vec3(0.0);

	// Convert sun position to screen space
	vec4 sunClipPos = gbufferProjection * vec4(mat3(gbufferModelView) * worldSunVector, 1.0);
	vec2 sunScreenPos = (sunClipPos.xy / sunClipPos.w) * 0.5 + 0.5;

	// Early exit if sun is behind camera
	if (sunClipPos.z < 0.0) return vec3(0.0);
	
	// Calculate sun visibility from eye skylight
	float sunVisibility = pow(eyeSkylightSmooth, 4.0);
	if (sunVisibility < 0.001) return vec3(0.0);
	
	// Check if sun is occluded by geometry (for glare only)
	float sunOcclusion = GetSunOcclusion(sunScreenPos);

	vec2 coord = screenCoord - 0.5;
	vec2 sunPos = sunScreenPos - 0.5;
	coord.x *= aspectRatio;
	sunPos.x *= aspectRatio;

	float fovFactor = max(gbufferProjection[1][1], 2.0);

	#ifdef LENS_GLARE
		vec2 v = coord - sunPos;
		float dist = length(v);
		float gDist = dist * 13.0 / fovFactor;
		float phase = atan(v.y, v.x) + 0.131;

		float glare = 2.0 - saturate(gDist) + sin(phase * 12.0) * saturate(gDist * 2.5 - 0.2);
		glare = glare * glare;
		gDist = gDist * gDist;
		glare *= 8e-5 / (gDist * gDist);
		glare = min(glare, 100.0);

		vec3 glareColor = vec3(glare * LENS_GLARE_BRIGHTNESS);
		glareColor = AdjustSaturation(glareColor, LENS_GLARE_SATURATION);
		lensFlare += glareColor * sunOcclusion; // Apply occlusion to glare only
	#endif

	#ifdef LENS_FLARE
		float size = 0.5 * fovFactor;
		float rainbowMult = LENS_FLARE_RAINBOW;
		vec3 flares = vec3(0.0);
	
		flares += LensFlare_Orb(coord, sunPos, 0.0, size * 0.01, rainbowMult) * 0.1;
		flares += LensFlare_Ring(coord, sunPos,  1.0, 0.02, 1.4, rainbowMult) * 0.01;
		flares += LensFlare_Ring(coord, sunPos, -1.0, 0.02, 1.4, rainbowMult) * 0.01;

		flares += LensFlare_Flare(coord, sunPos, -2.00, 0.05, size * 0.05, rainbowMult) * 0.5;
		flares += LensFlare_Flare(coord, sunPos, -0.90, 0.02, size * 0.03, rainbowMult) * 0.3;
		flares += LensFlare_Flare(coord, sunPos, -0.70, 0.01, size * 0.06, rainbowMult) * 0.5;
		flares += LensFlare_Flare(coord, sunPos, -0.55, 0.02, size * 0.02, rainbowMult) * 0.2;
		flares += LensFlare_Flare(coord, sunPos, -0.35, 0.02, size * 0.04, rainbowMult) * 0.7;
		flares += LensFlare_Flare(coord, sunPos, -0.25, 0.01, size * 0.15, rainbowMult) * vec3(0.3, 0.4, 0.38);
		flares += LensFlare_Flare(coord, sunPos, -0.25, 0.02, size * 0.08, rainbowMult) * 0.2;
		flares += LensFlare_Flare(coord, sunPos,  0.05, 0.01, size * 0.03, rainbowMult) * 0.1;
		flares += LensFlare_Flare(coord, sunPos,  0.30, 0.02, size * 0.20, rainbowMult) * vec3(0.2, 0.18, 0.14);
		flares += LensFlare_Flare(coord, sunPos,  1.20, 0.03, size * 0.10, rainbowMult) * 0.2;

		flares *= LENS_FLARE_BRIGHTNESS;
		flares = AdjustSaturation(flares, LENS_FLARE_SATURATION);
		lensFlare += flares; // Flares are less affected by occlusion
	#endif

	// Modulate by sunlight color and visibility
	vec3 sunlightColor = global.light.directIlluminance;
	lensFlare *= sunlightColor * sunVisibility; // Moderate scale

	return lensFlare;
}

#endif
