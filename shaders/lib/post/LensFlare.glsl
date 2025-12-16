/*
--------------------------------------------------------------------------------

	Revelation Shaders

	Copyright (C) 2024 HaringPro
	Apache License 2.0

	Pass: Lens flare and glare effects
	
	Based on: https://www.shadertoy.com/view/MdGSWy

--------------------------------------------------------------------------------
*/

#if defined LENS_GLARE || defined LENS_FLARE || defined LENS_HALO || defined LENS_ANAMORPHIC || defined LENS_DIFFRACTION || defined LENS_SHAFTS

#include "/lib/atmosphere/Common.glsl"

#define ORB_FLARE_COUNT 6.0
#define DISTORTION_BARREL 1.0

// Color saturation adjustment
vec3 AdjustSaturation(vec3 color, float saturation) {
	float luma = dot(color, vec3(0.299, 0.587, 0.114));
	return mix(vec3(luma), color, saturation);
}

// Check if sun is occluded by geometry (multi-sample within sun disc)
float GetSunOcclusionWithRadius(vec2 lightScreenPos, float radius) {
	// Only sample if within valid screen bounds (with margin)
	if (clamp(lightScreenPos, vec2(-0.2), vec2(1.2)) != lightScreenPos) return 1.0; // Assume visible if far off-screen
	
	// Calculate the angular radius of the sun/moon disc
	// Sun's angular diameter is ~0.53 degrees, radius ~0.0046 radians
	float fovFactor = gbufferProjection[1][1]; // Larger = narrower FOV
	float sunAngularRadius = 0.004 / fovFactor; // Scale with FOV
	
	int sampleCount = int(LENS_OCCLUSION_QUALITY);
	float visibleSamples = 0.0;
	
	// Sample center first
	vec2 centerPos = clamp(lightScreenPos, vec2(0.0), vec2(1.0));
	float centerDepth = texture(depthtex1, centerPos).x;
	if (centerDepth > 0.998) visibleSamples += 1.0;
	
	// Distribute samples in a spiral pattern within the sun's disc
	float goldenAngle = 2.399963; // Golden angle in radians for even distribution
	for (int i = 1; i < sampleCount; i++) {
		float r = sqrt(float(i) / float(sampleCount)); // Sqrt for even area distribution
		float theta = float(i) * goldenAngle;
		
		vec2 offset = vec2(cos(theta), sin(theta)) * r * sunAngularRadius;
		vec2 samplePos = clamp(lightScreenPos + offset, vec2(0.0), vec2(1.0));
		
		float depth = texture(depthtex1, samplePos).x;
		if (depth > 0.998) visibleSamples += 1.0;
	}
	
	// Return the ratio of visible samples (smooth area approximation)
	return visibleSamples / float(sampleCount);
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

vec3 LensFlare_Halo(vec2 coord, vec2 lightPos, float chromaOffset) {
	// Distance from light source
	float dist = length(coord - lightPos);
	
	// Create circular gradient that fades with distance
	float radius = 0.3;
	float haloIntensity = smoothstep(radius, 0.0, dist);
	haloIntensity = pow(haloIntensity, 2.0);
	
	// Add chromatic aberration for rainbow effect
	vec2 dir = normalize(coord - lightPos);
	float distR = length(coord - lightPos - dir * chromaOffset * 0.02);
	float distG = dist;
	float distB = length(coord - lightPos + dir * chromaOffset * 0.02);
	
	float r = smoothstep(radius, 0.0, distR);
	float g = smoothstep(radius, 0.0, distG);
	float b = smoothstep(radius, 0.0, distB);
	
	return vec3(r, g, b) * pow(vec3(r, g, b), vec3(2.0)) * 0.5;
}

vec3 LensFlare_Anamorphic(vec2 coord, vec2 lightPos, float orientation, float streakLength) {
	vec2 toLight = lightPos - coord;
	
	// Create horizontal or vertical streak based on orientation
	vec2 perpDir = orientation > 0.5 ? vec2(0.0, 1.0) : vec2(1.0, 0.0);
	vec2 parallelDir = orientation > 0.5 ? vec2(1.0, 0.0) : vec2(0.0, 1.0);
	
	float perpDist = abs(dot(toLight, perpDir));
	float parallelDist = abs(dot(toLight, parallelDir));
	
	// Horizontal/vertical streak with soft falloff, scaled by streakLength
	float streak = exp(-perpDist * 3.0) * smoothstep(1.5 * streakLength, 0.0, parallelDist);
	
	// Add chromatic aberration along the streak
	float offset = 0.02;
	float r = exp(-(perpDist - offset) * 3.0);
	float g = exp(-perpDist * 3.0);
	float b = exp(-(perpDist + offset) * 3.0);
	
	return vec3(r, g, b) * smoothstep(1.5 * streakLength, 0.0, parallelDist) * 0.15;
}

vec3 LensFlare_DiffractionSpike(vec2 coord, vec2 lightPos, int spikeCount, float spikeLength) {
	vec2 toLight = coord - lightPos;
	float dist = length(toLight);
	float angle = atan(toLight.y, toLight.x);
	
	float intensity = 0.0;
	for (int i = 0; i < spikeCount; i++) {
		float spikeAngle = PI * 2.0 * float(i) / float(spikeCount);
		float angleDiff = abs(mod(angle - spikeAngle + PI, PI * 2.0) - PI);
		
		// Sharp spike with faster distance falloff, scaled by spikeLength
		float spike = exp(-angleDiff * 50.0) * pow(max(0.0, 1.0 - dist / spikeLength), 2.0);
		intensity += spike;
	}
	
	// Add chromatic aberration
	vec2 dir = normalize(toLight);
	float r = intensity * (1.0 - dist * 0.3);
	float g = intensity;
	float b = intensity * (1.0 + dist * 0.3);
	
	return vec3(r, g, b) * 0.3;

}

vec3 LensFlare_LightShaft(vec2 coord, vec2 lightPos, float rotation) {
	vec2 toLight = lightPos - coord;
	float dist = length(toLight);
	float angle = atan(toLight.y, toLight.x) + rotation;
	
	// Create radial rays
	float rayPattern = abs(sin(angle * 6.0));
	rayPattern = pow(rayPattern, 3.0);
	
	// Distance falloff
	float falloff = smoothstep(0.8, 0.0, dist);
	
	return vec3(rayPattern * falloff * 0.08);
}

vec3 CalculateLensFlare(vec2 screenCoord) {
	vec3 lensFlare = vec3(0.0);

	#ifdef WORLD_THE_END
		// In The End, use black hole position for lens flare (computed from settings)
		float bhAzimuth = END_BLACKHOLE_AZIMUTH * 0.01745329;
		float bhAltitude = END_BLACKHOLE_ALTITUDE * 0.01745329;
		float bhCosAlt = cos(bhAltitude);
		vec3 blackHoleDir = normalize(vec3(cos(bhAzimuth) * bhCosAlt, sin(bhAltitude), sin(bhAzimuth) * bhCosAlt));
		
		// Check if black hole is occluded by the End planet
		// Planet parameters must match EndSky.glsl RenderEndPlanet
		float endPlanetOcclusion = 1.0;
		{
			const float Rground = 20e6;
			vec3 eye = vec3(0.0, Rground + 15e6, 0.0);
			
			// Planet animation time factor
			#if END_MANUAL_PLANET_CYCLE >= 0
				float timeFactor = fract(float(END_MANUAL_PLANET_CYCLE) / 360.0 + 0.282) * TAU;
			#else
				float timeFactor = fract(frameTimeCounter * ((1.0 / 60.0) / END_PLANET_CYCLE) + 0.282) * TAU;
			#endif
			
			// Planet rotation (must match RenderEndPlanet)
			float angleX = -1.57079633 + (0.2 * sin(timeFactor + 3.0) - 0.1);
			float angleY = timeFactor;
			
			mat3 eyeRotationMatrixX = mat3(1.0, 0.0, 0.0, 0.0, cos(angleX), -sin(angleX), 0.0, sin(angleX), cos(angleX));
			mat3 eyeRotationMatrixY = mat3(cos(angleY), 0.0, sin(angleY), 0.0, 1.0, 0.0, -sin(angleY), 0.0, cos(angleY));
			mat3 eyeRotationMatrix = eyeRotationMatrixX * eyeRotationMatrixY;
			
			// Transform black hole direction to planet's local space
			vec3 localRayDir = eyeRotationMatrix * blackHoleDir;
			
			// Ray-sphere intersection for planet occlusion
			vec3 L = -eye;
			float b = dot(localRayDir, L);
			float c = dot(L, L) - Rground * Rground;
			float discriminant = b * b - c;
			
			if (discriminant > 0.0) {
				float t = b - sqrt(discriminant);
				if (t > 0.0) {
					endPlanetOcclusion = 0.0; // Occluded by planet
				}
			}
		}
		
		// If planet is occluding, early out
		if (endPlanetOcclusion < 0.001) return vec3(0.0);
		
		bool isMoon = false;
		float intensityMult = 2.0 * endPlanetOcclusion; // Bright lens flare for black hole, modulated by planet occlusion
		
		// Use blackbody radiation color matching accretion disc temperature
		vec3 colorTint = vec3(1.0, 0.75, 0.5); // Warm orange glow
		
		vec4 lightClipPos = gbufferProjection * vec4(mat3(gbufferModelView) * blackHoleDir, 1.0);
	#else
		// Detect if it's sun or moon based on worldSunVector vs worldLightVector
		bool isMoon = dot(worldSunVector, worldLightVector) < 0.0;
		
		// Moon color correction: cooler and slightly dimmer
		float intensityMult = isMoon ? 0.5 : 1.0; // 50% brightness for moon (more visible at night)
		vec3 colorTint = isMoon ? vec3(0.75, 0.85, 1.0) : vec3(1.0); // Cool blue tint for moon

		// Use worldLightVector which automatically switches between sun and moon
		vec4 lightClipPos = gbufferProjection * vec4(mat3(gbufferModelView) * worldLightVector, 1.0);
	#endif
	vec2 lightScreenPos = (lightClipPos.xy / lightClipPos.w) * 0.5 + 0.5;

	// Smooth fade when light source goes behind camera
	float viewFade = smoothstep(-0.3, 0.1, lightClipPos.z);
	if (viewFade < 0.001) return vec3(0.0);
	
	// Calculate light visibility from eye skylight
	float lightVisibility = pow(eyeSkylightSmooth, 4.0);
	if (lightVisibility < 0.001) return vec3(0.0);
	
	vec2 coord = screenCoord - 0.5;
	vec2 lightPos = lightScreenPos - 0.5;
	coord.x *= aspectRatio;
	lightPos.x *= aspectRatio;

	float fovFactor = max(gbufferProjection[1][1], 2.0);
	
	// Scale occlusion sampling radius
	#ifdef WORLD_THE_END
		// For the End, use black hole radius (scaled to screen space)
		float occlusionRadius = (END_BLACKHOLE_RADIUS * 0.002) / fovFactor;
	#else
		// Sun's angular diameter is ~0.53 degrees, scale appropriately to screen space
		float occlusionRadius = 0.004 / fovFactor; // Smaller radius, inversely scaled by FOV
	#endif
	
	// Check if light source is occluded by geometry
	float lightOcclusion = GetSunOcclusionWithRadius(lightScreenPos, occlusionRadius);

	#ifdef LENS_GLARE
		vec2 v = coord - lightPos;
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
		lensFlare += glareColor * lightOcclusion; // Apply occlusion to glare only
	#endif

	#ifdef LENS_HALO
		vec3 halo = LensFlare_Halo(coord, lightPos, LENS_HALO_RAINBOW * 2.0);
		halo *= LENS_HALO_BRIGHTNESS;
		halo = AdjustSaturation(halo, LENS_HALO_SATURATION);
		lensFlare += halo * lightOcclusion;
	#endif

	#ifdef LENS_FLARE
		float size = 0.5 * fovFactor;
		float rainbowMult = LENS_FLARE_RAINBOW;
		vec3 flares = vec3(0.0);
	
		flares += LensFlare_Orb(coord, lightPos, 0.0, size * 0.01, rainbowMult) * 0.1;
		flares += LensFlare_Ring(coord, lightPos,  1.0, 0.02, 1.4, rainbowMult) * 0.01;
		flares += LensFlare_Ring(coord, lightPos, -1.0, 0.02, 1.4, rainbowMult) * 0.01;

		flares += LensFlare_Flare(coord, lightPos, -2.00, 0.05, size * 0.05, rainbowMult) * 0.5;
		flares += LensFlare_Flare(coord, lightPos, -0.90, 0.02, size * 0.03, rainbowMult) * 0.3;
		flares += LensFlare_Flare(coord, lightPos, -0.70, 0.01, size * 0.06, rainbowMult) * 0.5;
		flares += LensFlare_Flare(coord, lightPos, -0.55, 0.02, size * 0.02, rainbowMult) * 0.2;
		flares += LensFlare_Flare(coord, lightPos, -0.35, 0.02, size * 0.04, rainbowMult) * 0.7;
		flares += LensFlare_Flare(coord, lightPos, -0.25, 0.01, size * 0.15, rainbowMult) * vec3(0.3, 0.4, 0.38);
		flares += LensFlare_Flare(coord, lightPos, -0.25, 0.02, size * 0.08, rainbowMult) * 0.2;
		flares += LensFlare_Flare(coord, lightPos,  0.05, 0.01, size * 0.03, rainbowMult) * 0.1;
		flares += LensFlare_Flare(coord, lightPos,  0.30, 0.02, size * 0.20, rainbowMult) * vec3(0.2, 0.18, 0.14);
		flares += LensFlare_Flare(coord, lightPos,  1.20, 0.03, size * 0.10, rainbowMult) * 0.2;

		flares *= LENS_FLARE_BRIGHTNESS;
		flares = AdjustSaturation(flares, LENS_FLARE_SATURATION);
		lensFlare += flares * lightOcclusion; // Apply occlusion to flares
	#endif

	#ifdef LENS_ANAMORPHIC
		vec3 anamorphic = LensFlare_Anamorphic(coord, lightPos, LENS_ANAMORPHIC_ORIENTATION, LENS_ANAMORPHIC_LENGTH);
		anamorphic *= LENS_ANAMORPHIC_BRIGHTNESS;
		anamorphic = AdjustSaturation(anamorphic, LENS_ANAMORPHIC_SATURATION);
		lensFlare += anamorphic * lightOcclusion;
	#endif

	#ifdef LENS_DIFFRACTION
		vec3 diffraction = LensFlare_DiffractionSpike(coord, lightPos, int(LENS_DIFFRACTION_SPIKES), LENS_DIFFRACTION_LENGTH);
		diffraction *= LENS_DIFFRACTION_BRIGHTNESS;
		lensFlare += diffraction * lightOcclusion;
	#endif

	#ifdef LENS_SHAFTS
		vec3 shafts = LensFlare_LightShaft(coord, lightPos, frameTimeCounter * 0.05);
		shafts *= LENS_SHAFTS_BRIGHTNESS;
		lensFlare += shafts * lightOcclusion;
	#endif

	// Modulate by sunlight color and visibility
	vec3 sunlightColor = global.light.directIlluminance;
	lensFlare *= lightVisibility * 2.0 * intensityMult; // Reduced brightness (2.0 instead of 5.0)
	lensFlare *= colorTint; // Apply cool color tint for moon
	lensFlare *= viewFade; // Apply smooth fade when behind camera
	
	// Apply gamma curve to reduce overblown highlights
	lensFlare = pow(max(lensFlare, vec3(0.0)), vec3(2.2));

	return lensFlare;
}

#endif // LENS_GLARE || LENS_FLARE || ...

//================================================================================================//
// Screen-Space Bloom Lens Flare - Creates lens effects from ALL bright areas on screen
// Based on techniques from John Chapman and Epic Games
//================================================================================================//

#ifdef LENS_BLOOM_FLARE

// Apply barrel/pincushion distortion simulating a circular lens
// Strength > 0 = barrel distortion (edges pushed outward)
// Strength < 0 = pincushion distortion (edges pulled inward)
vec2 LensDistort(vec2 uv, float strength) {
	vec2 center = uv - 0.5;
	float dist = length(center);
	float dist2 = dist * dist;
	
	// Cubic distortion model (more realistic lens behavior)
	float distortion = 1.0 + strength * dist2 + strength * 0.5 * dist2 * dist2;
	
	return 0.5 + center * distortion;
}

// Apply spherical aberration - different focus at different radii
vec2 SphericalAberration(vec2 uv, float strength) {
	vec2 center = uv - 0.5;
	float dist = length(center);
	
	// Blur/shift increases with distance from center (spherical aberration)
	float aberration = dist * dist * strength;
	
	// Slight radial shift
	return uv + normalize(center + 0.001) * aberration;
}

// Sample scene with chromatic aberration and lens distortion
vec3 SampleSceneChromatic(vec2 uv, float chromaticOffset) {
	vec2 dir = uv - 0.5;
	float dist = length(dir);
	
	// Apply barrel distortion (simulates curved lens surface)
	float distortStrength = LENS_BLOOM_DISTORTION * 0.5;
	
	// Chromatic aberration with different distortion per channel
	// Red bends less, blue bends more (like real glass dispersion)
	vec2 uvR = LensDistort(uv + dir * chromaticOffset, distortStrength * 0.8);
	vec2 uvG = LensDistort(uv, distortStrength);
	vec2 uvB = LensDistort(uv - dir * chromaticOffset, distortStrength * 1.2);
	
	vec3 result;
	result.r = texture(colortex8, clamp(uvR, 0.0, 1.0)).r;
	result.g = texture(colortex8, clamp(uvG, 0.0, 1.0)).g;
	result.b = texture(colortex8, clamp(uvB, 0.0, 1.0)).b;
	
	return result;
}

// Extract bright areas above threshold
vec3 ThresholdBright(vec3 color, float threshold) {
	float brightness = max(max(color.r, color.g), color.b);
	float softKnee = 0.5;
	float knee = threshold * softKnee;
	float response = clamp((brightness - threshold + knee) / (2.0 * knee + 1e-5), 0.0, 1.0);
	response = response * response;
	return color * max(response, brightness - threshold) / max(brightness, 1e-5);
}

// Generate ghost images (reflections bouncing inside lens elements)
vec3 LensBloomGhosts(vec2 uv) {
	vec2 ghostVec = (0.5 - uv) * LENS_BLOOM_GHOST_DISPERSAL;
	vec3 result = vec3(0.0);
	
	for (int i = 0; i < LENS_BLOOM_GHOSTS; i++) {
		vec2 offset = ghostVec * pow(2.0, float(i));
		vec2 sampleUV = uv + offset;
		
		// Wrap around screen edges for ghost effect
		sampleUV = fract(sampleUV);
		
		// Distance-based falloff
		float falloff = 1.0 - length(sampleUV - 0.5) * 2.0;
		falloff = max(falloff, 0.0);
		falloff = falloff * falloff;
		
		// Chromatic aberration increases with distance
		float chromaAmount = LENS_BLOOM_CHROMATIC * (float(i) + 1.0);
		vec3 ghost = SampleSceneChromatic(sampleUV, chromaAmount);
		ghost = ThresholdBright(ghost, LENS_BLOOM_THRESHOLD);
		
		result += ghost * falloff / float(i + 1);
	}
	
	return result;
}

// Generate halo around bright areas
vec3 LensBloomHalo(vec2 uv) {
	vec2 dir = 0.5 - uv;
	float dist = length(dir);
	
	// Ring at specified radius
	float halo = 1.0 - abs(dist - LENS_BLOOM_HALO_RADIUS) / 0.2;
	halo = max(halo, 0.0);
	halo = halo * halo * halo;
	
	// Sample along the halo
	vec2 haloUV = 0.5 + normalize(dir) * LENS_BLOOM_HALO_RADIUS;
	haloUV = clamp(haloUV, 0.0, 1.0);
	
	vec3 haloColor = SampleSceneChromatic(haloUV, LENS_BLOOM_CHROMATIC * 2.0);
	haloColor = ThresholdBright(haloColor, LENS_BLOOM_THRESHOLD * 0.5);
	
	return haloColor * halo;
}

// Starburst pattern based on camera rotation
float StarburstMask(vec2 uv, float rotation) {
	vec2 center = uv - 0.5;
	float angle = atan(center.y, center.x) + rotation;
	
	// Create starburst pattern
	float starburst = sin(angle * 16.0) * 0.5 + 0.5;
	starburst = starburst * starburst;
	
	// Fade towards edges
	float dist = length(center);
	float fade = 1.0 - saturate(dist * 2.0);
	
	return starburst * fade;
}

// Full screen-space bloom lens flare
vec3 CalculateBloomLensFlare(vec2 screenCoord) {
	vec3 result = vec3(0.0);
	
	// Apply barrel distortion to simulate circular lens curvature
	vec2 distortedCoord = LensDistort(screenCoord, LENS_BLOOM_DISTORTION * 0.3);
	
	// Flip coordinates for lens simulation (light bounces)
	vec2 flippedUV = 1.0 - distortedCoord;
	
	// Apply spherical aberration for more realistic lens behavior
	vec2 aberratedUV = SphericalAberration(flippedUV, LENS_BLOOM_DISTORTION * 0.02);
	
	// Ghost images with distortion
	result += LensBloomGhosts(aberratedUV) * 0.5;
	
	// Halo with slight distortion
	result += LensBloomHalo(distortedCoord) * 0.3;
	
	// Starburst modulation (based on camera angle)
	float rotation = atan(gbufferModelView[0][0], gbufferModelView[0][2]);
	float starburst = StarburstMask(screenCoord, rotation);
	result *= 0.7 + starburst * 0.3;
	
	// Vignette - flares are stronger at edges
	float vignette = 1.0 - length(screenCoord - 0.5) * 0.5;
	result *= vignette;
	
	return result * LENS_BLOOM_INTENSITY;
}

#endif // LENS_BLOOM_FLARE
