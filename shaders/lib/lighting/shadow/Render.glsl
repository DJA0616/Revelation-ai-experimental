
#define PCSS_SEARCH_SAMPLES 8 // [4 6 8 10 12 14 16 18 20 22 24 26 28 30 32 48 64]
#define PCSS_FILTER_SAMPLES 16 // [4 6 8 10 12 14 16 18 20 22 24 26 28 30 32 48 64]

const float shadowDistanceRenderMul = 1.0; // [-1.0 1.0]
const float realShadowMapRes = float(shadowMapResolution) * MC_SHADOW_QUALITY;

//================================================================================================//

#include "Common.glsl"

// End dimension shadow rotation - must match Shadow.vert
#ifdef WORLD_THE_END
	// Build rotation matrix to rotate shadows from vanilla direction to black hole direction
	mat3 BuildEndShadowRotation() {
		// Black hole direction from settings (with -45-degree correction)
		float azimuthRad = (END_BLACKHOLE_AZIMUTH - 45.0) * 0.01745329;
		float altitudeRad = END_BLACKHOLE_ALTITUDE * 0.01745329;
		float cosAlt = cos(altitudeRad);
		vec3 blackHoleDir = normalize(vec3(cos(azimuthRad) * cosAlt, sin(altitudeRad), sin(azimuthRad) * cosAlt));
		
		// Get the vanilla shadow direction (the direction the shadow map is rendered from)
		vec3 vanillaLightDir = normalize(vec3(shadowModelViewInverse[2].xyz));
		
		// Build rotation matrix from vanilla to black hole direction using Rodrigues' formula
		vec3 axis = cross(vanillaLightDir, blackHoleDir);
		float axisLen = length(axis);
		
		if (axisLen < 0.001) {
			// Directions are nearly parallel
			if (dot(vanillaLightDir, blackHoleDir) > 0.0) {
				return mat3(1.0); // Same direction, no rotation
			} else {
				// Opposite direction, rotate 180 degrees around any perpendicular axis
				vec3 perp = abs(vanillaLightDir.x) < 0.9 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
				perp = normalize(cross(vanillaLightDir, perp));
				return mat3(
					2.0 * perp.x * perp.x - 1.0, 2.0 * perp.x * perp.y, 2.0 * perp.x * perp.z,
					2.0 * perp.y * perp.x, 2.0 * perp.y * perp.y - 1.0, 2.0 * perp.y * perp.z,
					2.0 * perp.z * perp.x, 2.0 * perp.z * perp.y, 2.0 * perp.z * perp.z - 1.0
				);
			}
		}
		
		axis /= axisLen;
		float cosAngle = dot(vanillaLightDir, blackHoleDir);
		float sinAngle = axisLen;
		
		// Rodrigues' rotation formula
		mat3 K = mat3(
			0.0, -axis.z, axis.y,
			axis.z, 0.0, -axis.x,
			-axis.y, axis.x, 0.0
		);
		
		return mat3(1.0) + sinAngle * K + (1.0 - cosAngle) * (K * K);
	}
#endif

vec3 WorldToShadowScreenSpace(in vec3 worldPos) {
	vec3 shadowClipPos = transMAD(shadowModelView, worldPos);
	
	#ifdef WORLD_THE_END
		// Apply same rotation as in shadow vertex shader
		shadowClipPos = BuildEndShadowRotation() * shadowClipPos;
	#endif
	
	shadowClipPos = projMAD(shadowProjection, shadowClipPos);

	return DistortShadowSpace(shadowClipPos) * 0.5 + 0.5;
}

vec3 WorldToShadowScreenSpace(in vec3 worldPos, out float distortionFactor) {
	vec3 shadowClipPos = transMAD(shadowModelView, worldPos);
	
	#ifdef WORLD_THE_END
		// Apply same rotation as in shadow vertex shader
		shadowClipPos = BuildEndShadowRotation() * shadowClipPos;
	#endif
	
	shadowClipPos = projMAD(shadowProjection, shadowClipPos);

	distortionFactor = CalcDistortionFactor(shadowClipPos.xy);
	return DistortShadowSpace(shadowClipPos, distortionFactor) * 0.5 + 0.5;
}

//================================================================================================//

uniform sampler2DShadow shadowtex1;
uniform sampler2D shadowtex0;
uniform sampler2D shadowcolor0;
uniform sampler2D shadowcolor1;

float BlockerSearch(in vec3 shadowScreenPos, in float dither, in float searchScale) {
	float blockerDepth = 0.0;
	float sumWeight = 0.0;

	vec2 searchRadius = searchScale * diagonal2(shadowProjection);

	// Quick gather: if nearby 2x2 block contains no blockers, skip detailed search
	{
		vec4 gatherDepth = textureGather(shadowtex0, shadowScreenPos.xy);
		float minGather = min(min(gatherDepth.x, gatherDepth.y), min(gatherDepth.z, gatherDepth.w));
		if (minGather > shadowScreenPos.z) {
			// no blocker nearby
			return 0.02;
		}
	}

	for (uint i = 0u; i < PCSS_SEARCH_SAMPLES; ++i) {
		vec2 sampleCoord = shadowScreenPos.xy + sampleVogelDisk(i, PCSS_SEARCH_SAMPLES, dither) * searchRadius;

		float sampleDepth = texelFetch(shadowtex0, ivec2(sampleCoord * realShadowMapRes), 0).x;
		float weight = step(sampleDepth, shadowScreenPos.z);

		blockerDepth += sampleDepth * weight;
		sumWeight += weight;
	}

	if (sumWeight <= 0.0) {
		// no blockers found
		return 0.02;
	}

	blockerDepth /= sumWeight;
	blockerDepth = (blockerDepth - shadowScreenPos.z) * shadowProjectionInverse[2].z * 5.0;

	return clamp(atmosphereModel.sun_angular_radius * 2.0 * blockerDepth, 0.02, 0.25);
}

vec3 CalculateWaterCaustics(in vec3 worldPos, in float waterDepth, in float dither) {
	vec3 surfacePos = worldPos - vec3(0.0, 1.0, 0.0);

	float caustics = 0.0;
	for (uint i = 0u; i < 16u; ++i) {
		vec3 samplePos = worldPos;
		samplePos.xz += sampleVogelDisk(i, 16, dither) * 0.15;

		vec2 sampleCoord = WorldToShadowScreenSpace(samplePos).xy;
		vec3 waveNormal = OctDecodeUnorm(texture(shadowcolor1, sampleCoord).xy);

		vec3 refractDir = refract(vec3(0.0, 1.0, 0.0), waveNormal, 1.0 / WATER_IOR);
		vec3 refractedPos = samplePos + refractDir * abs(1.0 / refractDir.y);

		caustics += saturate(1.0 - 20.0 * distance(surfacePos, refractedPos));
	}

	return -smin(-caustics, -0.1, 0.15) * saturate(exp2(-rLOG2 * waterExtinction * waterDepth));
}

vec3 PercentageCloserFilter(in vec3 shadowScreenPos, in vec3 worldPos, in float dither, in float blockerDepth, in float sssAmount) {
	const float rSteps = 1.0 / float(PCSS_FILTER_SAMPLES);

	vec2 penumbraRadius = blockerDepth * diagonal2(shadowProjection);

	// Adaptive filter sample count based on penumbra size (in texels)
	float penumbraSizeTex = length(penumbraRadius) * realShadowMapRes;
	float filterScale = clamp(penumbraSizeTex / 8.0, 0.25, 1.0);
	uint filterSamples = max(1u, uint(float(PCSS_FILTER_SAMPLES) * filterScale));

	vec3 result = vec3(0.0);
	vec2 waterData = vec2(0.0);
    // float sssDepth = 0.0;

	for (uint i = 0u; i < filterSamples; ++i) {
		vec2 offset = sampleVogelDisk(i, filterSamples, dither) * penumbraRadius;
		vec2 sampleCoord = shadowScreenPos.xy + offset;

		float sampleDepth1 = textureLod(shadowtex1, vec3(sampleCoord, shadowScreenPos.z), 0).x;

	#ifdef COLORED_SHADOWS
		ivec2 sampleTexel = ivec2(sampleCoord * realShadowMapRes);
		float sampleDepth0 = texelFetch(shadowtex0, sampleTexel, 0).x;
        // sssDepth += saturate(shadowScreenPos.z - sampleDepth0);

		if (step(shadowScreenPos.z, sampleDepth0) != sampleDepth1) {
			float waterMask = texelFetch(shadowcolor1, sampleTexel, 0).w;
			if (waterMask > EPS) {
				waterData += vec2(sampleDepth0 - shadowScreenPos.z, 1.0);
			} else {
				result += pow4(texelFetch(shadowcolor0, sampleTexel, 0).rgb) * sampleDepth1;
			}
		} else
	#endif
		result += sampleDepth1;
	}

	result *= rSteps;
	// sssDepth *= rSteps;

	#ifdef WATER_CAUSTICS
		if (waterData.y > EPS) {
			waterData.x /= waterData.y;

			float waterDepth = waterData.x * shadowProjectionInverse[2].z * 5.0;
			vec3 caustics = CalculateWaterCaustics(worldPos, waterDepth, dither);
			result = mix(result, caustics, waterData.y * rSteps);
		}
	#endif

	// result += exp2(32.0 * shadowProjectionInverse[2].z * sssDepth) * sssAmount;

	return result;
}

vec3 CalculatePCSS(in vec3 worldPos, in vec3 normalOffset, in float dither, in float sssAmount) {
	float distortionFactor;
	vec3 shadowScreenPos = WorldToShadowScreenSpace(worldPos + normalOffset, distortionFactor);
	// Shadow depth bias: compensate for the 0.2 z-scale in shadow distortion
	// Base bias + distance-dependent term + dithered offset to reduce banding
	float shadowBias = 4e-5 * (1.0 + distortionFactor) + 2e-6 * length(worldPos);
	shadowScreenPos.z -= shadowBias * (0.5 + dither * 0.5);

	dither *= TAU;

	vec3 pcss = vec3(1.0);
	if (saturate(shadowScreenPos) == shadowScreenPos) {
		float blockerDepth = BlockerSearch(shadowScreenPos, dither, 0.25 * distortionFactor);
		blockerDepth += sssAmount * SUBSURFACE_SCATTERING_RADIUS * (dither * 0.5 + 1.0);
		pcss = PercentageCloserFilter(shadowScreenPos, worldPos, dither, blockerDepth * distortionFactor, sssAmount);
	}

	return pcss;
}

//================================================================================================//

float ScreenSpaceShadow(in vec3 rayPos, in vec3 viewPos, in float dither, in float sssAmount) {
	vec3 rayDir = ViewToScreenSpace(viewLightVector * abs(viewPos.z) + viewPos) - rayPos;
	rayDir *= minOf((step(0.0, rayDir) - rayPos) / rayDir);
	rayDir *= inversesqrt(sdot(rayDir.xy));

	float viewDist = length(viewPos);
	
	// Fade out screen-space shadows near render distance edge
	float distanceFade = linearstep(shadowDistance * 0.7, shadowDistance * 0.9, viewDist);
	if (distanceFade > 0.99) return 1.0; // Early exit for far surfaces
	
	// Adaptive sample count for screen-space shadows based on view distance
	float viewFactor = clamp(1.0 - viewDist / shadowDistance, 0.2, 1.0);
	uint ssSamples = max(1u, uint(float(SCREEN_SPACE_SHADOWS_SAMPLES) * viewFactor));
	vec3 rayStep = rayDir * (0.05 / float(ssSamples));
	rayPos += (dither + 0.5) * rayStep;

	float diffTolerance = 5e-4 / viewDist + abs(rayStep.z);
    float absorption = exp2(-0.125 * viewDist / sssAmount);

	float result = 1.0;

	for (uint i = 0u; i < ssSamples; ++i, rayPos += rayStep) {
		if (saturate(rayPos.xy) != rayPos.xy || result < 1e-2) break;

		ivec2 sampleTexel = uvToTexel(rayPos.xy);
		float sampleDepth = loadDepth0(sampleTexel);

		#if defined DISTANT_HORIZONS
			if (sampleDepth > 1.0 - EPS) {
				sampleDepth = loadDepth0DH(sampleTexel);
				sampleDepth = ViewToScreenDepth(ScreenToViewDepthDH(sampleDepth));
			}
		#endif

		if (abs(sampleDepth - rayPos.z + diffTolerance) < diffTolerance && rayPos.z > sampleDepth) {
			result *= absorption;
		}
	}

	// Blend towards full shadow at render distance edge
	return mix(result, 1.0, distanceFade);
}