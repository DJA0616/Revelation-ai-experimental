/*
--------------------------------------------------------------------------------

	Revelation Shaders

	Copyright (C) 2024 HaringPro
	Apache License 2.0

	Pass: Compute refraction, combine translucent, reflections and fog

--------------------------------------------------------------------------------
*/

#define PASS_COMPOSITE

//======// Utility //=============================================================================//

#include "/lib/Utility.glsl"

//======// Output //==============================================================================//

/* RENDERTARGETS: 0,12 */
layout (location = 0) out vec3 sceneOut;
layout (location = 1) out float bloomyFogMask;

//======// Uniform //=============================================================================//

uniform usampler2D colortex11; // Volumetric Fog, linear depth

#include "/lib/universal/Uniform.glsl"

//======// SSBO //================================================================================//

#include "/lib/universal/SSBO.glsl"

//======// Struct //==============================================================================//

#include "/lib/universal/Material.glsl"

//======// Function //============================================================================//

#include "/lib/universal/Transform.glsl"
#include "/lib/universal/Fetch.glsl"
#include "/lib/universal/Random.glsl"

#include "/lib/atmosphere/Common.glsl"
#include "/lib/atmosphere/Bruneton08.glsl"

#include "/lib/atmosphere/Rainbow.glsl"
#include "/lib/atmosphere/CommonFog.glsl"

#include "/lib/SpatialUpscale.glsl"

#include "/lib/water/WaterFog.glsl"

#include "/lib/surface/BRDF.glsl"
#include "/lib/surface/SSRT.glsl"

// End dimension light direction override
#ifdef WORLD_THE_END
	vec3 ComputeBlackHoleDir() {
		float azimuthRad = END_BLACKHOLE_AZIMUTH * 0.01745329;
		float altitudeRad = END_BLACKHOLE_ALTITUDE * 0.01745329;
		float cosAlt = cos(altitudeRad);
		return normalize(vec3(cos(azimuthRad) * cosAlt, sin(altitudeRad), sin(azimuthRad) * cosAlt));
	}
	#define worldLightVector ComputeBlackHoleDir()
#endif

vec3 SafeNormalize(vec3 v, vec3 fallback) {
	float len2 = dot(v, v);
	return len2 > 1e-6 ? v * inversesqrt(len2) : fallback;
}

vec3 RefractWithTIR(in vec3 viewDir, in vec3 viewNormal, in float ior) {
	// Ensure normalized inputs and avoid NaN from zero length vectors
	vec3 nIn = SafeNormalize(viewNormal, viewNormal);
	vec3 v = SafeNormalize(viewDir, viewDir);

	// Determine if we are inside the medium; flip normal and eta accordingly
	float cosVN = dot(v, nIn);
	vec3 n = cosVN > 0.0 ? -nIn : nIn;
	float eta = cosVN > 0.0 ? ior : rcp(ior);

	float cosi = clamp(-dot(v, n), -1.0, 1.0);
	float sin2t = eta * eta * max(0.0, 1.0 - cosi * cosi);

	// Total internal reflection fallback
	if (sin2t >= 1.0) {
		return reflect(v, n);
	}

	return refract(v, n, eta);
}

vec2 CalculateRefractedCoord(ivec2 texelPos, in vec3 viewPos, in vec3 screenPos, in bool waterMask) {
	vec3 viewNormal = SafeNormalize(mat3(gbufferModelView) * FetchSurfaceNormal(texelPos), vec3(0.0, 0.0, 1.0));
	float viewLengthInv = inversesqrt(sdot(viewPos));
	vec3 viewDir = viewPos * viewLengthInv;

	vec3 refractedDir;
	if (waterMask) {
		vec3 viewGeometryNormal = SafeNormalize(mat3(gbufferModelView) * FetchGeometryNormal(texelPos), viewNormal);
		vec3 waveNormal = SafeNormalize(viewNormal - viewGeometryNormal, viewNormal);
		refractedDir = RefractWithTIR(viewDir, waveNormal, WATER_IOR);
	} else {
		refractedDir = RefractWithTIR(viewDir, viewNormal, GLASS_IOR);
	}

	#ifdef RAYTRACED_REFRACTION
		float dither = BlueNoise(texelPos, frameCounter);
		vec3 rayPos = screenPos;

		if (!ScreenSpaceRaytrace(viewPos, refractedDir, dither, 16, rayPos)) return screenPos.xy;

		vec2 refractedCoord = rayPos.xy;
	#else
		// Estimate refraction depth
		float depth1 = loadDepth1(texelPos);
		vec3 viewPos1 = ScreenToViewSpace(vec3(screenPos.xy, depth1));
		#if defined DISTANT_HORIZONS
			if (depth1 > 1.0 - EPS) {
				depth1 = loadDepth1DH(texelPos);
				viewPos1 = ScreenToViewSpaceDH(vec3(screenPos.xy, depth1));
			}
		#endif

		refractedDir *= min(distance(viewPos, viewPos1) * viewLengthInv, 8.0);
		refractedDir *= mix(0.125, 4.0, waterMask) * REFRACTION_STRENGTH;

		vec2 refractedCoord = ViewToScreenSpace(viewPos + refractedDir).xy;
	#endif

	float refractedDepth = loadDepth1(uvToTexel(refractedCoord));
	refractedCoord = mix(refractedCoord, screenPos.xy, step(refractedDepth, screenPos.z));

	vec2 edgeFade = smoothstep(0.8, 1.0, abs(refractedCoord * 2.0 - 1.0));
	return mix(refractedCoord, screenPos.xy, edgeFade);
}

//======// Main //================================================================================//
void main() {
    ivec2 screenTexel = ivec2(gl_FragCoord.xy);
    vec2 screenCoord = gl_FragCoord.xy * viewPixelSize;

	float depth = loadDepth0(screenTexel);

	vec3 screenPos = vec3(screenCoord, depth);
	vec3 viewPos = ScreenToViewSpace(screenPos);
	#if defined DISTANT_HORIZONS
		if (depth > 1.0 - EPS) {
			depth = screenPos.z = loadDepth0DH(screenTexel);
			viewPos = ScreenToViewSpaceDH(screenPos);
		}
	#endif

	uvec4 materialPack = loadMaterialPack(screenTexel);

	uint materialID = materialPack.y;
	bool glassMask = materialID == 2u;
	bool waterMask = materialID == 3u;

	// Process refraction
	ivec2 refractedTexel = screenTexel;
	if (glassMask || waterMask) {
		refractedTexel = uvToTexel(CalculateRefractedCoord(screenTexel, viewPos, screenPos, waterMask));
	}

    sceneOut = loadSceneMain(refractedTexel);

	vec3 worldPos = mat3(gbufferModelViewInverse) * viewPos;
	vec3 worldDir = normalize(worldPos);

	if (depth < 1.0) {
		vec4 translucent = ExtractSpecularTex(materialPack);

		// Particle translucent
		if (materialID == 500u) {
			vec3 diffuseLight = texelFetch(colortex3, screenTexel, 0).rgb;
			vec3 albedo = sRGBtoLinear(translucent.rgb);
			sceneOut = mix(sceneOut, albedo * diffuseLight, translucent.a);
		}

		// Translucent
		if (glassMask || waterMask) {
			if (glassMask) {
				// Absorption
				vec3 absorption = log2(translucent.rgb);
				absorption *= 2.0 * sqrt2(translucent.a);
				sceneOut *= exp2(absorption);

				// Emissive
				sceneOut += (2.0 * EMISSIVE_BRIGHTNESS) * Unpack2x8UX(materialPack.x) * cube(translucent.rgb * translucent.a);
			}

			// Apply specular lighting
			vec4 specularLight = texelFetch(colortex3, screenTexel, 0);
			sceneOut = sceneOut * specularLight.a + specularLight.rgb;
		}

		// Border fog
		#ifdef BORDER_FOG
			#if defined DISTANT_HORIZONS
				#define far float(dhRenderDistance)
			#endif

			if (isEyeInWater == 0) {
				// Calculate fog density based on horizontal distance and vertical angle
				float horizontalDist = length(worldPos.xz);
				float distanceFactor = saturate(horizontalDist * rcp(far));
				
				// Exponential fog density with configurable falloff
				float fogDensity = pow8(distanceFactor) * BORDER_FOG_FALLOFF;
				
				// Height-based attenuation for sky blending
				float heightFactor = saturate(worldDir.y * 3.0);
				fogDensity *= exp2(-4.0 * curve(heightFactor));
				
				// Calculate transmittance (Beer's law)
				float transmittance = exp2(-fogDensity);
				
				// Get sky radiance for in-scattering
				vec3 skyRadiance = GetSkyRadiance(worldDir, worldSunVector);
				
				// Apply fog as alpha blending: scene * transmittance + sky * (1 - transmittance)
				// This creates smooth terrain fade into sky
				sceneOut = sceneOut * transmittance + skyRadiance * (1.0 - transmittance);
			}
		#endif
	}

	// Initialize
	bloomyFogMask = 1.0;

	// Volumetric fog
	#ifdef VOLUMETRIC_FOG
		if (isEyeInWater == 0) {
			mat2x3 volFogData = VolumetricFogSpatialUpscale(screenTexel >> 1, -viewPos.z);
			sceneOut = ApplyFog(sceneOut, volFogData);
			bloomyFogMask = mean(volFogData[1]);
		}
	#endif

	float viewDistance = length(viewPos);
	float LdotV = dot(worldLightVector, worldDir);

	// Underwater fog
	if (isEyeInWater == 1) {
		#ifdef UW_VOLUMETRIC_FOG
			mat2x3 waterFog = VolumetricFogSpatialUpscale(screenTexel >> 1, -viewPos.z);
		#else
			mat2x3 waterFog = AnalyticWaterFog(eyeSkylightSmooth, viewDistance, LdotV);
		#endif
		sceneOut = ApplyFog(sceneOut, waterFog);
		bloomyFogMask = mean(waterFog[1]);
	}

	// Vanilla fog
	RenderVanillaFog(sceneOut, bloomyFogMask, viewDistance);

	#if DEBUG_NORMALS == 1
		sceneOut = FetchSurfaceNormal(screenTexel) * 0.5 + 0.5;
	#elif DEBUG_NORMALS == 2
		sceneOut = FetchGeometryNormal(screenTexel) * 0.5 + 0.5;
	#endif
}