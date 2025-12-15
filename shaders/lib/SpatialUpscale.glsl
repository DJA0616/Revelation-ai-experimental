#if defined PASS_DEFERRED_LIGHTING
#if defined SSILVB_ENABLED && defined SVGF_ENABLED
	vec3 SpatialUpscale(in ivec2 texel, in vec3 worldNormal, in float viewDistance, in float NdotV) {
		vec3 sum = texelFetch(colortex3, texel, 0).rgb;
		float sumWeight = 1.0;

		float sigmaZ = -3.0 * NdotV; // Tighter depth tolerance

		ivec2 offsetToBR = ivec2(halfViewSize.x, 0);
        ivec2 texelEnd = ivec2(halfViewEnd) - 1;

		for (uint i = 0u; i < 8u; ++i) {
			ivec2 sampleTexel = clamp(texel + offset3x3N[i], ivec2(1), texelEnd);

			vec3 prevData = texelFetch(colortex2, sampleTexel + offsetToBR, 0).rgb;

			// Check if sample is valid surface data (reject sky/clouds)
			// viewDistance encoded in prevData.z - sky pixels have very large or zero values
			float sampleDepth = prevData.z;
			if (sampleDepth < 0.1 || sampleDepth > 1e5) continue; // Reject invalid depth samples

			// Improved normal-based weight with tighter threshold
			float normalDot = saturate(dot(OctDecodeSnorm(prevData.xy), worldNormal));
			if (normalDot < 0.5) continue; // Stricter rejection threshold
			// Edge-aware normal gate with smoother falloff
			float normalWeight = pow(normalDot, 8.0);

			// Only compute depth-based falloff for candidates that pass normal test
			float depthDiff = abs(sampleDepth - viewDistance);
			// Tighter depth gate to reduce cross-surface bleeding
			float depthGate = depthDiff * (-sigmaZ);
			if (depthGate > 6.0) continue;

			float depthWeight = exp2(depthDiff * sigmaZ);
			// Stronger rolloff near the gate
			depthWeight *= saturate(1.0 - depthGate * 0.2);

			float weight = normalWeight * depthWeight;
			if (weight < 0.01) continue; // Higher minimum threshold

			vec3 sampleLight = texelFetch(colortex3, sampleTexel, 0).rgb;

			sum += sampleLight * weight;
			sumWeight += weight;
		}

		return sum * rcp(sumWeight);
	}
#endif
#endif

//================================================================================================//

#if defined PASS_COMPOSITE
#if defined VOLUMETRIC_FOG || defined UW_VOLUMETRIC_FOG
	mat2x3 UnpackFogData(in uvec3 data) {
		vec2 unpackedZ = unpackHalf2x16(data.z);
		vec3 scattering = vec3(unpackHalf2x16(data.x), unpackedZ.x);
		vec3 transmittance = vec3(unpackUnorm2x16(data.y), unpackedZ.y);
		return mat2x3(scattering, transmittance);
	}

	mat2x3 VolumetricFogSpatialUpscale(in ivec2 texel, in float linearDepth) {
		const ivec2 offset[4] = ivec2[4](ivec2(1, 0), ivec2(-1, 0), ivec2(0, 1), ivec2(0, -1));

		// Clamp slope so near-camera depth jitter does not dominate weights
		float sigmaZ = -64.0 / max(linearDepth, 4.0);
		mat2x3 sum = UnpackFogData(texelFetch(colortex11, texel, 0).rgb);
		float sumWeight = 1.0;

		for (uint i = 0u; i < 4u; ++i) {
			ivec2 sampleTexel = texel + offset[i];
			uvec4 sampleFogData = texelFetch(colortex11, sampleTexel, 0);

			float sampleDepth = uintBitsToFloat(sampleFogData.w);
			float depthDiff = abs(sampleDepth - linearDepth);
			float depthGate = depthDiff * (-sigmaZ);
			// cheap early-skip for distant samples
			if (depthGate > 12.0) continue;
			float weight = exp2(depthDiff * sigmaZ);
			// soften falloff near the gate to reduce temporal flicker on edges
			float soften = saturate(1.0 - depthGate * 0.06);
			weight = max(weight * soften, 0.02 * soften);

			sum += UnpackFogData(sampleFogData.rgb) * weight;
			sumWeight += weight;
		}

		sum *= rcp(sumWeight);
		return sum;
	}
#endif
#endif