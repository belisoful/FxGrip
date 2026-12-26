/* FxGripShader
{
    parameters: [
        { id: 1, type: "float", name: "Gain", key: "gain", default: 1, minimum: 0, maximum: 4 },
    ],
}
*/

struct TintUniforms {
    float gain;
};

fragment float4 fxGripShaderFragment(FxGripShaderVertexOut in [[stage_in]],
                                     texture2d<float> source [[texture(0)]],
                                     constant TintUniforms &uniforms [[buffer(0)]])
{
    float4 color = source.read(uint2(in.position.xy));
    return float4(color.rgb * uniforms.gain, color.a);
}
