"""Circuit packet ABIs and NVIDIA-XV schedule projection (no transport dependency)."""
from dataclasses import dataclass
import hashlib
import json

NVIDIA_XV_ABI = "helios-circuit-nvidia-xv/1"
ORIGINAL_ABI = "helios-circuit-original/1"


@dataclass(frozen=True)
class Channel:
    family: str
    a: tuple  # (i,j,relative time)
    b: tuple | None
    directions: tuple
    observable: int = 0


@dataclass(frozen=True)
class Geometry:
    distance: int = 15
    abi: str = NVIDIA_XV_ABI

    def __post_init__(self):
        if self.distance < 3 or self.distance % 2 != 1:
            raise ValueError("distance must be odd and >=3")
        if self.abi not in (NVIDIA_XV_ABI, ORIGINAL_ABI):
            raise ValueError("unknown circuit ABI")

    @property
    def x(self): return self.distance + 1
    @property
    def z(self): return (self.distance - 1) // 2
    @property
    def rounds(self): return self.distance
    @property
    def input_round_bytes(self): return (self.x * self.z + 7) // 8
    @property
    def channel_counts(self):
        x, z = self.x, self.z
        return ((x-1)*z, (x-1)*z+1, x*z, (x-2)*z,
                (x-2)*z-1, (x-2)*(z if self.abi == NVIDIA_XV_ABI else z-1))
    @property
    def correction_bits(self): return sum(self.channel_counts)
    @property
    def correction_round_bytes(self): return (self.correction_bits + 7) // 8
    @property
    def response_bytes(self): return 3 + self.rounds * self.correction_round_bytes
    @property
    def request_bytes(self): return 2 + self.rounds * self.input_round_bytes

    def channels(self):
        """LSB-indexed adapted correction channels, directly used to generate RTL."""
        if self.abi != NVIDIA_XV_ABI:
            raise ValueError("original framing supported, but no NVIDIA mapping claimed")
        x, z = self.x, self.z
        channels = []
        for i in range(1,x):
            for j in range(1,z+1):
                a = (i-1,j-1,0)
                b = (i,j-1,0) if i%2 else ((i,j,0) if j<z else None)
                channels.append(Channel("NS", a,b,(1,0)))
        for i in range(1,x):
            for j in range(z):
                if i%2 == 0:
                    a,b,dirs = (i,j,0),(i-1,j,0),(3,2)
                elif j == 0:
                    a,b,dirs = (i-1,j,0),None,(2,3)
                else:
                    a,b,dirs = (i,j-1,0),(i-1,j,0),(3,2)
                channels.append(Channel("EW",a,b,dirs,int(b is None)))
        channels.append(Channel("EW",(x-1,z-1,0),None,(3,2)))
        for i in range(x):
            for j in range(z):
                channels.append(Channel("UD",(i,j,0),(i,j,1),(5,4)))
        for i in range(1,x):
            for j in range(1,z+1):
                if i%2 or j<z:
                    b=(i,j-1,1) if i%2 else (i,j,1)
                    channels.append(Channel("DIAG_NS",(i-1,j-1,0),b,(7,6)))
        for i in range(1,x):
            for j in range(z):
                if i%2 == 0:
                    channels.append(Channel("DIAG_EW",(i-1,j,0),(i,j,1),(8,9)))
                elif j>0:
                    channels.append(Channel("DIAG_EW",(i-1,j,0),(i,j-1,1),(8,9)))
        for i in range(x-2):
            for j in range(z):
                channels.append(Channel("HOOK",(i,j,0),(i+2,j,1),(11,10)))
        assert len(channels) == self.correction_bits
        return channels

    def graph(self):
        edges = {}
        for k in range(self.rounds):
            for cidx,c in enumerate(self.channels()):
                ends = tuple(sorted((i,j,k+t) for i,j,t in (c.a,c.b))) if c.b else ((c.a[0],c.a[1],k),)
                if any(t >= self.rounds for _,_,t in ends): continue
                key=(ends,c.observable)
                if key in edges: raise ValueError("duplicate masked edge")
                edges[key]=(k,cidx)
        return edges

    def manifest(self):
        edges = [{"endpoints":ends,"observable":mask,"round":slot[0],"channel":slot[1]}
                 for (ends,mask),slot in sorted(self.graph().items())]
        graph_hash=hashlib.sha256(json.dumps(edges,separators=(",",":"),sort_keys=True).encode()).hexdigest()
        return {"abi":self.abi,"distance":self.distance,"geometry":[self.x,self.z,self.rounds],
                "request_bytes":self.request_bytes,"response_bytes":self.response_bytes,
                "correction_bits_per_round":self.correction_bits,"channel_counts":self.channel_counts,
                "graph_sha256":graph_hash,"graph_edges":len(edges),"weight":2,
                "approximation":"uniform-weight X-marginal; ignores DEM probabilities and X/Z correlations",
                "response_header":"uint8 iteration modulo256; uint16 algorithm cycles big-endian modulo65536",
                "counter_scope":"reset to1 during MEASUREMENT_LOADING; increments GROW/MERGE/PEELING only",
                "service_timing":"not measured by algorithm counter; no physical-clock claim",
                "projection":"one X observable only; other detector family not decoded"}


def detector_pu(plaquette, time, distance=15):
    """180-degree source-plaquette reflection; NOT detector-coordinate sorting."""
    sx,sy=plaquette
    i=(2*distance-sy)//2
    numerator=sx-2-2*(i%2)
    if sy%2 or numerator%4: raise ValueError("not an NVIDIA-XV X stabilizer")
    j=numerator//4
    g=Geometry(distance)
    if not (0<=i<g.x and 0<=j<g.z and 0<=time<g.rounds):
        raise ValueError("plaquette outside graph")
    return i,j,time


def unpack_response(response, geometry):
    """Parse either circuit framing, including the original 1143-byte d15 ABI.

    The serializer emits MSB-first and pads the final byte on the LOW side.
    This function does not assert original-graph compatibility with NVIDIA.
    """
    g=geometry
    if len(response)!=g.response_bytes: raise ValueError("wrong circuit response length")
    padding=g.correction_round_bytes*8-g.correction_bits
    planes=[]
    for k in range(g.rounds):
        begin=3+k*g.correction_round_bytes
        value=int.from_bytes(response[begin:begin+g.correction_round_bytes],"big")
        if value & ((1<<padding)-1): raise ValueError("nonzero serializer padding")
        planes.append(value>>padding)
    return {"iterations_mod256":response[0],
            "cycles_mod65536":int.from_bytes(response[1:3],"big"),"correction_planes":planes}


class CircuitCodec:
    def __init__(self, mapping):
        if mapping["schema"] != "helios-nvidia-detector-map/1": raise ValueError("unknown map schema")
        self.mapping=mapping
        self.geometry=Geometry(mapping["distance"])
        self.channels=tuple(self.geometry.channels())
        if mapping["graph_sha256"] != self.geometry.manifest()["graph_sha256"]:
            raise ValueError("mapping graph mismatch")

    @classmethod
    def from_file(cls,path):
        with open(path) as f: return cls(json.load(f))

    def validate_circuit_text(self,text):
        if hashlib.sha256(text.encode()).hexdigest()!=self.mapping["circuit_text_sha256"]:
            raise ValueError("circuit does not match record-parity proof")

    def encode(self,detectors):
        if len(detectors)!=len(self.mapping["detectors"]): raise ValueError("full detector width required")
        g=self.geometry
        planes=[0]*g.rounds
        for bit,row in zip(detectors,self.mapping["detectors"]):
            if bit not in (0,1): raise ValueError("nonbinary detector")
            if not bit: continue
            if row["terminal"]:
                raise ValueError("terminal isolate must be zero")
            if row["family"] != "X": continue
            i,j,k=row["pu"]
            planes[k] |= 1<<(i*g.z+j)
        return b"\x01\x02"+b"".join(p.to_bytes(g.input_round_bytes,"little") for p in planes)

    def expected_boundary(self,detectors):
        # Reuse the request validator: full width, binary inputs and zero isolates.
        self.encode(detectors)
        return sorted(tuple(row["pu"]) for bit,row in zip(detectors,self.mapping["detectors"])
                      if bit and row["pu"] is not None)

    def validate_response(self,response,detectors):
        parsed=self.parse(response)
        if parsed["correction_boundary"]!=self.expected_boundary(detectors):
            raise ValueError("correction boundary does not match relevant input X syndrome")
        return parsed

    def parse(self,response):
        g=self.geometry
        parsed=unpack_response(response,g)
        values=parsed["correction_planes"]
        prediction=0
        boundary=set()
        for k,value in enumerate(values):
            while value:
                low_bit=value & -value
                c=self.channels[low_bit.bit_length()-1]
                value ^= low_bit
                if c.b and k+c.b[2]>=g.rounds: raise ValueError("inactive terminal channel correction")
                prediction ^= c.observable
                for endpoint in (c.a,c.b):
                    if endpoint is None: continue
                    i,j,t=endpoint
                    v=(i,j,k+t)
                    if v in boundary: boundary.remove(v)
                    else: boundary.add(v)
        return {**parsed,"prediction":prediction,"correction_boundary":sorted(boundary)}
