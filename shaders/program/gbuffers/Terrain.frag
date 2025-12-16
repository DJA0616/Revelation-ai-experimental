
//======// Utility //=============================================================================//

#include "/lib/Utility.glsl"

//======// Output //==============================================================================//

/* RENDERTARGETS: 6,7,8 */
layout (location = 0) out vec4 albedoOut;
layout (location = 1) out uvec4 materialOut;
layout (location = 2) out vec4 normalOut;

#if defined PARALLAX && defined PARALLAX_SHADOW && !defined PARALLAX_DEPTH_WRITE
/* RENDERTARGETS: 6,7,8,0 */
layout (location = 3) out float parallaxShadowOut;
#endif

//======// Input //===============================================================================//

#if defined NORMAL_MAPPING
	flat in mat3 tbnMatrix;
	#define flatNormal tbnMatrix[2]
#else
	flat in vec3 flatNormal;
#endif

in vec3 vertColor;
in vec2 texCoord;
in vec2 lightmap;
flat in uint materialID;

#if defined PARALLAX || defined AUTO_GENERATED_NORMAL || defined AUTO_GENERATED_POM
	in vec2 tileBase;
	flat in vec2 tileScale;
	flat in vec2 tileOffset;

	in vec3 tangentViewPos;
#endif

//======// Uniform //=============================================================================//

uniform sampler2D tex;

#if defined NORMAL_MAPPING
	uniform sampler2D normals;
#endif

#if defined SPECULAR_MAPPING && defined MC_SPECULAR_MAP
    uniform sampler2D specular;
#endif

#include "/lib/universal/Uniform.glsl"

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

//======// Function //============================================================================//

// Interleaved Gradient Noise
// https://www.iryoku.com/next-generation-post-processing-in-call-of-duty-advanced-warfare/
// https://blog.demofox.org/2022/01/01/interleaved-gradient-noise-a-different-kind-of-low-discrepancy-sequence/
float InterleavedGradientNoiseTemporal(in vec2 coord) {
	#ifdef TAA_ENABLED
        coord += 5.588238 * float(frameCounter % 64);
	#endif
    return fract(52.9829189 * fract(0.06711056 * coord.x + 0.00583715 * coord.y));
}

#if defined PARALLAX || defined AUTO_GENERATED_POM
	#include "/lib/universal/Transform.glsl"
	#include "/lib/surface/Parallax.glsl"
#endif

#ifdef AUTO_GENERATED_NORMAL
	vec2 serializeCoord(in vec2 uv) {
		return mix(1.0 - fract(uv), fract(uv), mod(floor(uv), 2.0));
	}

	#define loadAlbedo(uv) texture(tex, tileOffset + tileScale * serializeCoord(uv))

	vec3 AutoGenerateNormal() {
		vec2 bias = (4.0 / AGN_RESOLUTION) / tileScale;

		// Sample albedo - compiler can potentially vectorize these
		vec4 sampleR = loadAlbedo(tileBase + vec2(bias.x, 0.0));
		vec4 sampleL = loadAlbedo(tileBase - vec2(bias.x, 0.0));
		vec4 sampleU = loadAlbedo(tileBase + vec2(0.0, bias.y));
		vec4 sampleD = loadAlbedo(tileBase - vec2(0.0, bias.y));

		// Compute luminance inline with alpha premultiplication (saves 4 function calls + 4 multiplies)
		const vec3 lumCoeff = vec3(0.2126, 0.7152, 0.0722);
		float heightR = dot(sampleR.rgb, lumCoeff) * sampleR.a;
		float heightL = dot(sampleL.rgb, lumCoeff) * sampleL.a;
		float heightU = dot(sampleU.rgb, lumCoeff) * sampleU.a;
		float heightD = dot(sampleD.rgb, lumCoeff) * sampleD.a;

		// Get normal from height differences - clamp to prevent extreme values
		vec2 delta = clamp(vec2(heightL - heightR, heightD - heightU), -1.0, 1.0) * AGN_STRENGTH;

		// Fast normalize using rsqrt
		float invLen = inversesqrt(dot(delta, delta) + 0.5625); // 0.5625 = 0.75^2
		return vec3(delta * invLen, 0.75 * invLen);
	}
#endif

//======// Main //================================================================================//
void main() {
	float dither = InterleavedGradientNoiseTemporal(gl_FragCoord.xy);

	#ifdef PARALLAX
		#define ReadTexture(tex) textureGrad(tex, parallaxCoord, texGrad[0], texGrad[1])

		mat2 texGrad = mat2(dFdx(texCoord), dFdy(texCoord));

		vec2 parallaxCoord = texCoord;

		vec4 normalTex = ReadTexture(normals);

		#ifdef PARALLAX_DEPTH_WRITE
			gl_FragDepth = gl_FragCoord.z;
		#endif

		// For auto-generated POM, always apply parallax since height comes from albedo
		// For resource pack POM, check if height map exists (normalTex.w < 0.999)
		#ifdef AUTO_GENERATED_POM
			const bool hasHeightMap = true;
		#else
			bool hasHeightMap = normalTex.w < 0.999;
		#endif

		if (hasHeightMap) {
			float parallaxFade = exp2(-0.1 * max0(length(tangentViewPos) - 2.0));

			vec3 offsetCoord = CalculateParallax(normalize(tangentViewPos), dither);
			parallaxCoord = atlasCoord(offsetCoord.xy);

			normalTex = ReadTexture(normals);

			DecodeNormalTex(normalTex.xyz);

			if (offsetCoord.z < 0.999 && parallaxFade > EPS) {
				#ifdef PARALLAX_DEPTH_WRITE
					gl_FragDepth = ViewToScreenDepth(ScreenToViewDepth(gl_FragDepth) - oms(offsetCoord.z) * AGP_PARALLAX_DEPTH);
				#elif defined PARALLAX_SHADOW
					if (dot(tbnMatrix[2], worldLightVector) > 1e-3) {
						parallaxShadowOut = CalculateParallaxShadow(worldLightVector * tbnMatrix, offsetCoord, dither) * parallaxFade;
					}
				#endif
				#ifdef PARALLAX_BASED_NORMAL
					#ifdef AUTO_GENERATED_POM
						#define sampleHeightPBN(uv) AutoGenerateHeight(uv)
					#else
						#define sampleHeightPBN(uv) textureGrad(normals, atlasCoord(uv), texGrad[0], texGrad[1]).w
					#endif

					vec2 bias = 1e-2 * tileScale;
					float heightR = sampleHeightPBN(offsetCoord.xy + vec2(bias.x, 0.0));
					float heightL = sampleHeightPBN(offsetCoord.xy - vec2(bias.x, 0.0));
					float heightU = sampleHeightPBN(offsetCoord.xy + vec2(0.0, bias.y));
					float heightD = sampleHeightPBN(offsetCoord.xy - vec2(0.0, bias.y));

					// Vectorize delta computation for better ALU scheduling
					vec2 delta = vec2(heightL - heightR, heightD - heightU) * 2.0;

					vec3 pbN = vec3(delta, step(abs(delta.x) + abs(delta.y), 1e-3));
					normalTex.xyz = mix(normalTex.xyz, pbN, parallaxFade * oms(pbN.z));
				#endif
			}
		} else {
			DecodeNormalTex(normalTex.xyz);
		}

		normalOut.zw = OctEncodeUnorm(normalize(tbnMatrix * normalTex.xyz));
	#else
		#define ReadTexture(tex) texture(tex, texCoord)

		#if defined NORMAL_MAPPING
			#ifdef AUTO_GENERATED_NORMAL
				vec3 normalTex = AutoGenerateNormal();
			#else
				vec3 normalTex = ReadTexture(normals).xyz;
				DecodeNormalTex(normalTex);
			#endif

			normalOut.zw = OctEncodeUnorm(normalize(tbnMatrix * normalTex));
		#else
			normalOut.zw = OctEncodeUnorm(flatNormal);
		#endif
	#endif

	vec4 albedo = ReadTexture(tex);

	if (albedo.a < 0.1) { discard; return; }

	albedoOut = vec4(albedo.rgb * vertColor, 1.0);

	#ifdef WHITE_WORLD
		albedoOut = vec4(1.0);
	#endif

	normalOut.xy = OctEncodeUnorm(flatNormal);

	materialOut.x = PackupDithered2x8U(lightmap, dither);
	materialOut.y = materialID;

	#if defined SPECULAR_MAPPING && defined MC_SPECULAR_MAP
		vec4 specularTex = ReadTexture(specular);
		materialOut.z = Packup2x8U(specularTex.xy);
		materialOut.w = Packup2x8U(specularTex.zw);
	#endif
}