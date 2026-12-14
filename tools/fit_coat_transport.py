"""Optional NumPy refit / held-out integration for BSDF_Coat.hlsl. Prints, never writes.

Use visible-normal quadrature, including the broad Kulla-Conty term. Fit a
symmetric, separable residual to the product transmission, not a color gain.
The constant white substrate isolates angular transport from spectral Fresnel.
The regression in verify_bsdf.py and the HLSL hemisphere integration
in verify_lighting.py do not require NumPy or depend on the fit generator.
"""
import argparse
import numpy as np

import verify_bsdf as ref


class Integrator:
    def __init__(self, samples):
        self.lut = ref.Lut("GGX_MS", 128, "f", True)
        self.table = np.array(self.lut.rows)
        self.b_fit = ref.source_fits()[0]
        self.centers = (np.arange(128) + .5) / 128
        self.cosines = (np.arange(1024) + .5) / 1024
        self.dx, self.dy = np.array(tuple(ref.sample_disk(samples))).T

    def vndf(self, mu, r):
        alpha = r*r
        vx = np.sqrt(1-mu*mu)
        length = np.hypot(alpha*vx, mu)
        x, z = alpha*vx/length, mu/length
        t = .5*(1+z)
        y = (1-t)*np.sqrt(1-self.dx**2) + t*self.dy
        nz = np.sqrt(np.maximum(0, 1-self.dx**2-y*y))
        hx = alpha*(-z*y+x*nz)
        hy = alpha*self.dx
        hz = np.maximum(0, x*y+z*nz)
        inv_norm = 1/np.sqrt(hx*hx+hy*hy+hz*hz)
        vh = (vx*hx+mu*hz)*inv_norm
        light = 2*vh*hz*inv_norm-mu
        valid = light > 0
        light = light[valid]
        weight = light*(mu+length)/(light*length+mu*np.sqrt(alpha**2+(1-alpha**2)*light**2))
        return light, weight/len(self.dx), (1-np.clip(vh[valid],0,1))**5

    def ggx(self, r, mu):
        i, j, t = self.lut.coordinate(r)
        a, b, e, _ = ((1-t)*self.table[i]+t*self.table[j]).T
        a, b = np.interp(mu,self.centers,a), np.interp(mu,self.centers,b)
        if r < .30:
            h = r*r/(r*r+mu)
            lost = h*h*(1-h)/(1.524466+h*(7.426976*h-4.463662))
            blend = np.clip((.02-mu)*128,0,1)*np.clip((.30-r)*10,0,1)
            b += blend*(1-lost-a-b)
        return a,b,e[0]

    def basis(self, mu, c, base, eta, k, validate=False):
        r = min(1, (2*k*c**8+base**8)**.125)
        f = ref.f0_from_ior(eta)
        fm = ref.fms(ref.b_avg_fresnel(f), self.ggx(c,.5)[2])

        def coat(x):
            a,b,_ = self.ggx(c,x)
            return k*(f*a+b+fm*np.maximum(0,1-a-b))

        a,b,e = self.ggx(c,mu)
        _, w, schlick = self.vndf(mu,c)
        top = k*((w*(f+(1-f)*schlick)).sum()+fm*max(0,1-a-b))
        avg = k*ref.avg_spec(self.b_fit,c,e,f)
        l, single, _ = self.vndf(mu,r)
        a,b,e = self.ggx(r,mu)
        t = self.cosines
        al,bl,_ = self.ggx(r,t)
        multi = 2*t/len(t)*np.maximum(0,1-al-bl)*max(0,1-a-b)/max(1e-12,1-e)
        light = np.concatenate((l,t))
        ev, el = coat(mu), coat(light)
        internal = ref.mix(np.sqrt(ev*el),avg,ref.coat_lobe_spread(r))
        w = np.concatenate((single,multi))*(1-ev)*(1-el)/np.maximum(1e-4,1-internal)
        energy = w.sum()
        if validate:
            fn = ref.coat_residual(r,c,f)
            correction = np.maximum(0,1+k*(fn(mu,ev)+fn(light,el)))
            return top + (w*correction).sum() - 1

        def functions(m, reflectance):
            h = r*r/(r*r+m+.01)
            x = k*h*(1-m)**2
            return x, h*x, h*h*x, x*.08/(m+.08), x*reflectance

        x,y,t,d,g = [o*energy+(w*i).sum() for o,i in zip(functions(mu,ev),functions(light,el))]
        return [x,x*r,x*c,x*r*r, y,y*r,y*c,y*r*r, t,t*r,t*c,(x-y)*f,
                d,d*r,d*r*r,d*r*c,d*c,d*c*c,d*r**3, g,g*c,g*r,g*r*r,g*f], 1-top-energy


def cases(seed, count):
    rng = np.random.default_rng(seed)
    for i in range(count):
        u,c,r,e = rng.random(4)
        # Independent polished and broad lobes, including fractional coatings.
        if i % 4 == 0:
            yield .005+.03*u*u, .025+.125*c, .025+.2*r, 1.03+1.97*e, rng.uniform(.05,1)
        else:
            yield .005+.995*u**3, .025+.975*c**1.35, .025+.975*r, 1.03+1.97*e, rng.choice([.3,.5,.8,1.,1.])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--validate", action="store_true", help="use independent inputs and the shipped coefficients")
    args = parser.parse_args()
    engine = Integrator(8192 if args.validate else 4096)
    if not args.validate:
        h = np.arange(.01,.99,.002)
        loss = np.array([1-engine.vndf(.001*(1-v)/v,np.sqrt(.001))[1].sum() for v in h])
        print("Smith denominator", np.linalg.lstsq(np.column_stack((loss,loss*h,loss*h*h)),
                                                 (1-h)*h*h,rcond=None)[0])
    samples = list(cases(333,10000) if args.validate else cases(730,22600))
    if args.validate:
        error = np.abs([engine.basis(*p,validate=True) for p in samples])
    else:
        matrix, target = map(np.array,zip(*(engine.basis(*p) for p in samples)))
        weights = np.ones(len(target))
        for _ in range(20):
            left = matrix.T*weights
            p = np.linalg.solve(left@matrix + .00015*np.eye(matrix.shape[1]), left@target)
            residual = matrix@p-target
            weights = .75*weights+.25*np.minimum(30,abs(residual/.004)**2.5)
        print("Coefficients in basis order:", np.round(p,5))
        error = abs(matrix@p-target)
    print("abs error percentiles 50/95/99/100:", np.percentile(error,[50,95,99,100]))
    print("worst (view, coat, base, IOR, weight)", samples[error.argmax()])
    if args.validate and not np.all(error <= .02):
        raise SystemExit("Coat white furnace exceeds 2%")


if __name__ == "__main__":
    main()
