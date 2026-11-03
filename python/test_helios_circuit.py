import unittest
from helios_circuit import CircuitCodec, Geometry, NVIDIA_XV_ABI, ORIGINAL_ABI, detector_pu, unpack_response


class CircuitCodecTest(unittest.TestCase):
    def setUp(self):
        self.g=Geometry()
        self.mapping={"schema":"helios-nvidia-detector-map/1","distance":15,
                      "graph_sha256":self.g.manifest()["graph_sha256"],
                      "detectors":[{"family":"X","terminal":False,"pu":[0,0,0]},
                                   {"family":"Z","terminal":False,"pu":None},
                                   {"family":"X","terminal":True,"pu":None}]}
        self.codec=CircuitCodec(self.mapping)

    def response(self,planes):
        return b"\x01\x12\x34"+b"".join(v.to_bytes(77,"big") for v in planes)

    def test_wire_geometry(self):
        self.assertEqual(self.g.abi,NVIDIA_XV_ABI)
        self.assertEqual(self.g.channel_counts,(105,106,112,98,97,98))
        self.assertEqual((self.g.request_bytes,self.g.response_bytes),(212,1158))
        original=Geometry(15,ORIGINAL_ABI)
        self.assertEqual((original.correction_bits,original.response_bytes),(602,1143))
        self.assertEqual(len(self.g.graph()),8835)

    def test_original_diagonal_framing_and_padding(self):
        g=Geometry(15,ORIGINAL_ABI)
        # Set one bit in each family and highest valid bit; original has six LOW pad bits.
        values=sum(1<<i for i in (0,105,211,323,421,518,601))
        response=b"\x01\xff\xff"+(values<<6).to_bytes(76,"big")+bytes(76*14)
        parsed=unpack_response(response,g)
        self.assertEqual(parsed["correction_planes"],[values]+[0]*14)
        self.assertEqual(parsed["cycles_mod65536"],65535)
        with self.assertRaises(ValueError): unpack_response(response[:-1]+b"\x01",g)

    def test_packet_bit_and_plane_order(self):
        packet=self.codec.encode([1,1,0])
        self.assertEqual(packet,b"\x01\x02\x01"+bytes(209))
        with self.assertRaises(ValueError): self.codec.encode([0,0,1])
        with self.assertRaises(ValueError): self.codec.encode([1])
        with self.assertRaises(ValueError): self.codec.encode([2,0,0])

    def test_response_must_correct_input_boundary(self):
        empty=self.response([0]*15)
        self.assertEqual(self.codec.validate_response(empty,[0,1,0])["prediction"],0)
        self.assertEqual(self.codec.expected_boundary([1,0,0]),[(0,0,0)])
        with self.assertRaises(ValueError): self.codec.validate_response(empty,[1,0,0])
        ci=next(i for i,c in enumerate(self.codec.channels) if c.a==(0,0,0) and c.b is None)
        values=[0]*15;values[0]=1<<ci
        self.assertEqual(self.codec.validate_response(self.response(values),[1,1,0])["prediction"],1)

    def test_every_active_correction_channel(self):
        for (ends,mask),(k,ci) in self.g.graph().items():
            values=[0]*15;values[k]=1<<ci
            result=self.codec.parse(self.response(values))
            self.assertEqual(result["prediction"],mask)
            self.assertEqual(result["correction_boundary"],list(ends))
            self.assertEqual(result["cycles_mod65536"],0x1234)
        with self.assertRaises(ValueError): self.codec.parse(bytes(1143))
        values=[0]*15;values[-1]=1<<211  # temporal edge beyond final round
        with self.assertRaises(ValueError): self.codec.parse(self.response(values))

    def test_source_plaquette_reflection(self):
        self.assertEqual(detector_pu([2,2],0),(14,0,0))
        self.assertEqual(detector_pu([28,28],14),(1,6,14))
        with self.assertRaises(ValueError): detector_pu([3,2],0)


if __name__=="__main__": unittest.main()
