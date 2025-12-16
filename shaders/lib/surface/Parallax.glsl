uniform ivec2 atlasSize;

#define atlasCoord(coord) (tileOffset + tileScale * fract(coord))
#define atlasTexel(coord) ivec2((tileOffset + tileScale * fract(coord)) * vec2(atlasSize))

//================================================================================================//
// Auto Generated POM Height
//================================================================================================//

#ifdef AUTO_GENERATED_POM
	// Serialize coordinates to handle texture wrapping properly
	vec2 agpSerializeCoord(in vec2 uv) {
		return mix(1.0 - fract(uv), fract(uv), mod(floor(uv), 2.0));
	}
	
	// Sample height from albedo luminance
	float AutoGenerateHeight(in vec2 coord) {
		vec2 atlasUV = tileOffset + tileScale * agpSerializeCoord(coord);
		vec4 albedo = textureLod(tex, atlasUV, 0.0);
		
		// Convert to luminance for height
		const vec3 lumCoeff = vec3(0.2126, 0.7152, 0.0722);
		float height = dot(albedo.rgb, lumCoeff) * albedo.a;
		
		// Optionally invert (some textures look better with dark=high)
		#if AGP_INVERT
			height = 1.0 - height;
		#endif
		
		return height;
	}
	
	// Fetch height at texel coordinate
	float AutoGenerateHeightTexel(in vec2 coord) {
		ivec2 texelCoord = ivec2((tileOffset + tileScale * agpSerializeCoord(coord)) * vec2(atlasSize));
		vec4 albedo = texelFetch(tex, texelCoord, 0);
		
		const vec3 lumCoeff = vec3(0.2126, 0.7152, 0.0722);
		float height = dot(albedo.rgb, lumCoeff) * albedo.a;
		
		#if AGP_INVERT
			height = 1.0 - height;
		#endif
		
		return height;
	}
	
	#define AGP_PARALLAX_DEPTH AGP_DEPTH
#else
	#define AGP_PARALLAX_DEPTH PARALLAX_DEPTH
#endif

//================================================================================================//
// Parallax Mapping
//================================================================================================//

const float rSteps = 1.0 / float(PARALLAX_SAMPLES);

// Height sampling macro - uses auto-generated or resource pack height
#ifdef AUTO_GENERATED_POM
	#define sampleHeightTexel(coord) AutoGenerateHeightTexel(coord)
#else
	#define sampleHeightTexel(coord) texelFetch(normals, atlasTexel(coord), 0).a
#endif

vec3 CalculateParallax(in vec3 tangentDir, in float dither) {
    vec3 rayStep = vec3(tangentDir.xy, 1.0) * -rSteps;
    rayStep.xy *= AGP_PARALLAX_DEPTH / tangentDir.z;

    vec3 rayPos = vec3(tileBase, 1.0) + rayStep * dither;

    float sampleHeight;
    for (uint i = 0u; i < PARALLAX_SAMPLES && sampleHeight < rayPos.z; ++i) {
        rayPos += rayStep;
        sampleHeight = sampleHeightTexel(rayPos.xy);
    }

    // Refine the parallax mapping (binary search)
    #ifdef PARALLAX_REFINEMENT
        rayPos -= rayStep;
        rayStep *= 0.5;

        for (uint i = 0u; i < PARALLAX_REFINEMENT_STEPS; ++i) {
            sampleHeight = sampleHeightTexel(rayPos.xy);

            rayPos += rayStep * (step(sampleHeight, rayPos.z) * 2.0 - 1.0);
            rayStep *= 0.5;
        }

        rayPos += rayStep * 2.0;
    #endif

    return rayPos;
}

float CalculateParallaxShadow(in vec3 tangentDir, in vec3 rayPos, in float dither) {
    vec3 rayStep = vec3(tangentDir.xy, 1.0) * rayPos.z * rSteps;
    rayStep.xy *= AGP_PARALLAX_DEPTH / tangentDir.z;
    rayPos += rayStep * dither;

    for (uint i = 0u; i < PARALLAX_SAMPLES; ++i) {
        float sampleHeight = sampleHeightTexel(rayPos.xy);

        if (sampleHeight > rayPos.z) return 1.0;
        rayPos += rayStep;
    }

    return 0.0;
}