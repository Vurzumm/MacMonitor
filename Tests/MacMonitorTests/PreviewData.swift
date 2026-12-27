@testable import MacMonitor

enum PreviewData {
    static var example: Sample {
        var s = Sample()
        s.camera = false
        let rows: [(String,Kind,Double,Int,Visibility)] = [
            ("Echo Notes",.app,4.2,86,.exited),("Orbit Drive",.app,82,1300,.noWindow),("Safari",.app,3.1,620,.visible),
            ("WindowServer",.system,6.8,312,.service),("mds",.system,0.6,74,.service),("sync-worker",.other,0.1,19,.service)]
        s.groups = rows.enumerated().map { i,r in
            let sig = Signer(apple:(2...4).contains(i),team:i < 2 ? "EXAMPLE" : "",identifier:"example\(i)")
            let member = Member(id:TaskID(pid:Int32(i+1),start:0),parent:1,name:i == 0 ? "EchoAudioHelper" : r.0,path:"",cpu:r.2,memory:UInt64(r.3)*1048576,signer:sig,main:i != 0,audio:i == 0 ? .microphone : nil)
            return AppGroup(id:r.0,name:r.0,kind:r.1,signer:sig,members:[member],visibility:r.4,front:i == 2)
        }
        return s
    }
}
