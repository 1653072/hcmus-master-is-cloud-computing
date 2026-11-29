# Báo cáo Lab 02: Xây dựng Private Cloud với VMware Workstation và TrueNAS

**Môn học:** Điện toán đám mây, Thạc sĩ Hệ thống Thông tin, Trường Đại học Khoa học Tự nhiên (ĐHQG-HCM)  
**Giảng viên:** TS. Ngô Huy Biên  
**Nhóm:** 02

| MSSV | Họ và tên | Email |
|---|---|---|
| 25C12034 | Nguyễn Đăng Quang | 25C1203455@student.hcmus.edu.vn |
| 25C12010 | Trần Kiến Quốc | 25C1201085@student.hcmus.edu.vn |
| 25C12003 | Phan Trần Khanh | 25C1200330@student.hcmus.edu.vn |
| 25C12031 | Dương Tấn Huỳnh Phong | 25C1203199@student.hcmus.edu.vn |
| 25C12029 | Đào Khoa Nguyên | 25C1202965@student.hcmus.edu.vn |

> Toàn bộ output console của từng bước nằm trong [`run-log.md`](run-log.md) (do `scripts/run-all.ps1` sinh ra); các ảnh chụp màn hình nằm trong [`../images/`](../images/).

## 1. Giới thiệu

Lab 01 sử dụng public cloud (AWS), nơi compute, network và storage là các dịch vụ được quản lý sẵn. Trong Lab 02, nhóm tự xây dựng lại ba lớp này dưới dạng một **private cloud** nhỏ trên phần cứng do nhóm kiểm soát:

- **compute**: một hypervisor, VMware Workstation Pro 25H2, chạy các máy ảo;
- **network**: một mạng ảo (VMnet8, 192.168.244.0/24) dùng chung cho các máy ảo và máy chủ lưu trữ;
- **máy ảo (workload)**: một VM Windows Server 2022 và một VM Ubuntu 24.04, có kết nối SSH từ Windows (client) đến Linux (server);
- **storage**: một máy chủ TrueNAS SCALE 25.10 với năm ổ dữ liệu ảo gộp thành một pool RAID, cung cấp lưu trữ dạng file (SMB và NFS) và dạng block (iSCSI).

Đề bài ưu tiên cài ESXi trên nền Workstation. Trên laptop của nhóm, hypervisor của Windows (Hyper-V / Virtualization-Based Security) đang bật, nên Workstation chạy trên Windows Hypervisor Platform và không thể chuyển VT-x/EPT vào máy ảo: ESXi lồng (nested) sẽ không chạy được VM (bước kiểm tra host đã báo điều này, §4.1). Theo mục 3 của đề bài ("trường hợp gặp khó khăn về phần cứng trong việc đáp ứng yêu cầu của ESXi, các bạn có thể làm trực tiếp trên VMware Workstation Pro"), nhóm dùng chính Workstation làm hypervisor. Các bước cài ESXi vẫn được giữ trong [`guides/02-esxi.md`](../guides/02-esxi.md) để dùng trên máy không bật Hyper-V.

Giống Lab 01, mọi bước đều được viết thành script (PowerShell trên host và trên Windows, bash trên Linux và TrueNAS), nên toàn bộ bài lab được dựng lại chỉ với một lệnh `scripts/run-all.ps1`, và từng bước đều có thể xem lại và chạy lại. Phần lý thuyết dựa trên Chương 1, 2, 3 và 9 của sách *Mastering VMware vSphere 6.7* [1].

## 2. Kiến trúc Datacenter

```mermaid
flowchart TB
    subgraph host["Máy vật lý: laptop Windows 11, i7-1355U (10 nhân / 12 luồng), 40 GB RAM, SSD"]
        subgraph hv["Hypervisor: VMware Workstation Pro 25H2 (25.0.0)"]
            subgraph net["Mạng VMnet8 (NAT) 192.168.244.0/24, gateway/DNS .2, host adapter .1"]
                win["lab02-windows<br/>Windows Server 2022 (2 vCPU, 4 GB, 60 GB)<br/>win-vm 192.168.244.32<br/>SSH client, SMB client, iSCSI initiator"]
                lin["lab02-linux<br/>Ubuntu Server 24.04.5 (2 vCPU, 2 GB, 20 GB)<br/>linux-vm 192.168.244.31<br/>SSH server, NFS client"]
                subgraph nas["lab02-truenas: TrueNAS SCALE 25.10 (2 vCPU, 6 GB) 192.168.244.20"]
                    boot[("boot-pool<br/>ổ NVMe 32 GB")]
                    pool[("pool 'tank': RAIDZ1<br/>4 × 20 GB SATA + 1 hot spare")]
                    smb["SMB share 02_smb<br/>/mnt/tank/lab02/02_smb"]
                    nfs["NFS export<br/>/mnt/tank/lab02/02_nfs"]
                    isc["iSCSI target 02-block (alias 02_block)<br/>zvol tank/lab02/02_block, 10 GB"]
                    pool --> smb
                    pool --> nfs
                    pool --> isc
                end
            end
        end
    end

    win -- "SSH :22" --> lin
    win -- "SMB 3.1.1 :445" --> smb
    lin -- "NFSv4.2 :2049" --> nfs
    win -- "iSCSI :3260" --> isc
```

| Lớp datacenter | Datacenter thực tế | Bài lab của nhóm |
|---|---|---|
| Vật lý | Các rack server, switch, tủ đĩa | Một laptop (i7-1355U, 40 GB RAM, SSD) |
| Hypervisor (compute) | ESXi trên mỗi host | VMware Workstation Pro 25H2 (type 2, chạy trên Windows Hypervisor Platform) |
| Quản lý | vCenter Server | Thư viện VM của Workstation + CLI `vmrun`, điều khiển bằng script |
| Network | Switch vật lý + vSwitch, VLAN | VMnet8: switch ảo của Workstation có NAT và DHCP |
| Storage | Tủ đĩa SAN/NAS (RAID) | VM TrueNAS SCALE, 5 ổ dữ liệu ảo, ZFS RAIDZ1 + hot spare |
| Workload | VM của khách hàng | `win-vm` (Windows Server 2022), `linux-vm` (Ubuntu 24.04) |

### 2.1 Network

Có một mạng Layer 2 duy nhất là 192.168.244.0/24: mạng NAT VMnet8 của VMware. Mỗi VM có một card mạng ảo nối vào mạng này, ra internet qua NAT gateway 192.168.244.2 (cần để cài package), và host truy cập được VM qua host adapter 192.168.244.1. Tất cả máy chủ dùng IP tĩnh.

| Máy | IP | Vai trò |
|---|---|---|
| Laptop (adapter VMnet8) | 192.168.244.1 | Chạy script, mở web UI của TrueNAS |
| NAT gateway / DNS | 192.168.244.2 | Truy cập internet |
| `truenas` | 192.168.244.20 | Storage: SMB, NFS, iSCSI, web UI |
| `linux-vm` | 192.168.244.31 | SSH server, NFS client |
| `win-vm` | 192.168.244.32 | SSH client, SMB client, iSCSI initiator |

### 2.2 Storage

| Thành phần | Cấu hình |
|---|---|
| Ổ đĩa | 1 ổ boot NVMe 32 GB + 5 ổ dữ liệu SATA 20 GB (`lab02-truenas-data1..5.vmdk`, `disk.EnableUUID=TRUE`) |
| RAID | ZFS pool `tank`: một vdev RAIDZ1 gồm 4 ổ (sda–sdd) + 1 hot spare (sde); 79 GB thô, 55,6 GiB dùng được |
| Dataset | `tank/lab02/02_smb` (preset SMB), `tank/lab02/02_nfs` (generic) |
| Block volume | zvol `tank/lab02/02_block`, 10 GB, sparse |
| SMB | share `02_smb` → `/mnt/tank/lab02/02_smb`, user `labuser` |
| NFS | export `/mnt/tank/lab02/02_nfs` cho 192.168.244.0/24, root map thành root |
| iSCSI | portal 0.0.0.0:3260, initiator group "allow all", target `02-block` (alias `02_block`), extent `02_block` → LUN 0 |

**Vì sao chọn RAIDZ1 kèm spare.** Với năm ổ bằng nhau, RAIDZ1 trên bốn ổ cho dung lượng dùng được bằng ba ổ (55,6 GiB) và chịu được hỏng một ổ; ổ thứ năm là hot spare, ZFS sẽ tự động resilver sang ổ này khi có ổ hỏng. RAIDZ2 trên cả năm ổ cho cùng dung lượng và chịu được hỏng hai ổ, nhưng không có spare; mirror cho hiệu năng I/O ngẫu nhiên tốt hơn nhưng chỉ còn 40 GB. Với mục tiêu của bài lab là minh hoạ RAID, RAIDZ1 + spare thể hiện được cả parity lẫn việc tự động rebuild.

**Lưu trữ file và lưu trữ block.** SMB và NFS là giao thức *file*: TrueNAS quản lý file system (ZFS) và client đọc ghi file, nên nhiều client có thể dùng chung một thư mục. iSCSI là giao thức *block* (SAN): TrueNAS cung cấp một volume thô (zvol), client tự phân vùng và định dạng nó như một ổ đĩa cục bộ. TrueNAS không thấy được các file bên trong, và mỗi lúc chỉ nên có một client mount volume này.

**Đặt tên.** Các tên bắt buộc dùng số thứ tự nhóm 02: đường dẫn SMB `mnt/tank/lab02/02_smb`, đường dẫn NFS `mnt/tank/lab02/02_nfs`, tên iSCSI `02_block`. Tên iSCSI (IQN) chỉ cho phép chữ thường, chữ số, `.`, `-` và `:`, nên TrueNAS từ chối tên target `02_block`. Vì vậy script tạo target với tên `02-block` (IQN `iqn.2005-10.org.freenas.ctl:02-block`) và alias `02_block`; extent, zvol và nhãn volume trên Windows đều tên là `02_block`.

## 3. Triển khai

### 3.1 Cấu trúc thư mục

| Đường dẫn | Mục đích |
|---|---|
| `config.env`, `.env` | Số nhóm, sơ đồ IP, tên pool/dataset, kiểu RAID (`.env` = cấu hình ghi đè cục bộ) |
| `scripts/run-all.ps1` | Chạy lần lượt bước 00–10, ghi log từng bước, sinh `reports/run-log.md` |
| `scripts/NN-*.ps1` | Mỗi yêu cầu một script (bảng bên dưới) |
| `scripts/host/` | Phía host: tạo VM (`New-LabVm.ps1`), điều khiển console VNC, tạo seed ISO, cấu hình TrueNAS qua SSH |
| `scripts/truenas/06-setup-storage.sh` | Chạy trên TrueNAS: pool, dataset, SMB, NFS, iSCSI, dịch vụ (qua `midclt`) |
| `scripts/linux/` | Chạy trên VM Linux: SSH server, chép file NFS, chép file iSCSI; template autoinstall Ubuntu |
| `scripts/windows/` | Chạy trên VM Windows: SSH client, chép file SMB, chép file iSCSI; template `autounattend.xml` |
| `guides/` | Các bước tương tự làm bằng tay, và hướng dẫn cho ESXi / vCenter |

### 3.2 Các bước triển khai

```mermaid
flowchart TB
    subgraph p1["Hypervisor + network"]
        direction LR
        s1["01 kiểm tra host<br/>Workstation, VMnet8"]
    end
    subgraph p2["VM (cài đặt tự động)"]
        direction LR
        s2["02 VM TrueNAS<br/>1 + 5 ổ"] --> s3["03 VM Linux<br/>Ubuntu autoinstall"] --> s4["04 VM Windows<br/>autounattend.xml"]
    end
    subgraph p3["Dịch vụ"]
        direction LR
        s5["05 SSH<br/>Windows → Linux"] --> s6["06 storage TrueNAS<br/>RAID, SMB, NFS, iSCSI"]
    end
    subgraph p4["Sử dụng storage"]
        direction LR
        s7["07 chép SMB<br/>(Windows)"] --> s8["08 chép NFS<br/>(Linux)"] --> s9["09 iSCSI<br/>(Windows)"] --> s10["10 kiểm tra"]
    end
    p1 --> p2 --> p3 --> p4
```

| Bước | Yêu cầu | Script thực hiện | Lần chạy cuối |
|---|---|---|---|
| 01 | 1 hypervisor + 1 network | Kiểm tra Workstation 25H2, CPU/RAM/ổ đĩa, VMnet8 = 192.168.244.0/24, dịch vụ NAT và DHCP | 0,2 phút |
| 02 | VM 5 ổ + TrueNAS | `New-LabVm.ps1 -Role truenas` (boot NVMe 32 GB + 5 × 20 GB SATA), cài TrueNAS qua console VNC, sau đó đặt IP tĩnh, SSH key và bật dịch vụ SSH | 2,5 phút (chạy tiếp sau khi cài) |
| 03 | VM Linux | Ubuntu 24.04 autoinstall từ seed ISO cloud-init (user, SSH key, IP tĩnh) | 12,6 phút |
| 04 | VM Windows | Windows Server 2022 Evaluation từ `autounattend.xml`; lần đăng nhập đầu đặt IP tĩnh và cài OpenSSH | 9,7 phút |
| 05 | SSH Windows → Linux | `05-setup-linux-vm.sh` (OpenSSH server, NFS/iSCSI client), `05-setup-windows-vm.ps1` (OpenSSH client, firewall, kiểm tra kết nối), key cho user Windows, `05-ssh-to-linux.ps1` | 0,6 phút |
| 06 | RAID + SMB/NFS/iSCSI | `06-setup-storage.sh` trên TrueNAS qua `midclt`: RAIDZ1 + spare, dataset, zvol, user/share SMB, export NFS, portal/initiator/target/extent/LUN iSCSI, dịch vụ | 0,4 phút |
| 07 | Windows → SMB | `07-smb-copy.ps1`: map `\\192.168.244.20\02_smb`, chép một file | 0,2 phút |
| 08 | Linux → NFS | `08-nfs-copy.sh`: mount export vào `/mnt/nfs`, chép một file | < 0,1 phút |
| 09 | iSCSI | `09-iscsi-copy.ps1`: discover và kết nối target, khởi tạo GPT + NTFS, chép một file | 0,3 phút |
| 10 | Kiểm tra | Liệt kê pool, dataset, share, dịch vụ, file và phiên iSCSI trên TrueNAS và trên hai client | 0,1 phút |

Mỗi bước bỏ qua phần việc đã làm xong, nên khi có lỗi chỉ cần chạy tiếp bằng `run-all.ps1 -From <N>`. Việc cài hệ điều hành hoàn toàn tự động: Ubuntu đọc seed cloud-init, Windows đọc `autounattend.xml` từ ổ CD thứ hai, còn bộ cài TrueNAS (không hỗ trợ cấu hình trước) được điều khiển bằng cách gửi phím vào console VNC có sẵn của VM (`vnc_console.py`).

### 3.3 Đối chiếu yêu cầu

| Yêu cầu | Thực hiện | Minh chứng |
|---|---|---|
| Vẽ kiến trúc datacenter | §2 | |
| 1 hypervisor | VMware Workstation Pro 25H2 (không dùng được ESXi vì Hyper-V đang bật, §1) | Hình 1 |
| 1 network | VMnet8 192.168.244.0/24 (NAT) | Hình 1, §2.1 |
| ≥ 1 VM Windows và ≥ 1 VM Linux trên network đó | `lab02-windows` (192.168.244.32), `lab02-linux` (192.168.244.31) | Hình 1, 10 |
| SSH từ Windows (client) đến Linux (server) | bước 05 | Hình 10 |
| Storage | VM TrueNAS SCALE 25.10 | Hình 2 |
| VM có 5 ổ ảo chạy TrueNAS | bước 02 | Hình 3 |
| Cấu hình RAID | RAIDZ1 (4 ổ) + 1 spare | Hình 4, 5 |
| SMB share `mnt/pool/dataset/<nhóm>_smb` | `/mnt/tank/lab02/02_smb`, share `02_smb` | Hình 6, 7 |
| NFS share `mnt/pool/dataset/<nhóm>_nfs` | `/mnt/tank/lab02/02_nfs` | Hình 6, 7 |
| iSCSI share `<nhóm>_block` | target `02-block` alias `02_block`, extent/zvol `02_block` | Hình 7, 8 |
| Chép file từ Windows vào SMB | bước 07 | Hình 11, 12, 9 |
| Chép file từ Linux vào NFS | bước 08 | Hình 13, 9 |
| iSCSI: kết nối, khởi tạo ổ đĩa, chép file | bước 09 (Windows) | Hình 14–16, 9 |
| Không bắt buộc: NFS datastore + VM trên đó, vCenter | Không thực hiện: cần ESXi (§4.6) | |
| Video | Thuyết trình + demo, có mặt tất cả thành viên | (link video sẽ bổ sung) |

## 4. Kết quả

Cả mười bước đều kết thúc với kết quả **OK** (xem [`run-log.md`](run-log.md)). Các ảnh chụp màn hình bên dưới được chụp sau khi chạy xong, trên console của các VM và trên web UI của TrueNAS.

### 4.1 Hypervisor và network

Bước kiểm tra host ghi nhận Workstation Pro 25.0.0 (build 24995812), CPU Intel Core i7-1355U thế hệ 13 với 10 nhân / 12 luồng, 40 GB RAM và 275 GB trống trên ổ chứa VM. Bước này cũng báo rằng hypervisor của Windows đang chạy, đây là lý do không dùng ESXi (§1). VMnet8 là 192.168.244.0/24, host adapter ở .1, NAT gateway ở .2, và các dịch vụ NAT, DHCP của VMware đang chạy.

![Hình 1: VMware Workstation với ba VM của bài lab đang chạy](../images/workstation-vms.png)

*Hình 1: Thư viện VM của Workstation với `lab02-truenas`, `lab02-linux` và `lab02-windows` đang chạy trên VMnet8 (console đang hiển thị VM Windows).*

### 4.2 TrueNAS và RAID

TrueNAS SCALE 25.10.0 (Goldeye) chạy với hostname `truenas` tại 192.168.244.20. Boot pool nằm trên ổ NVMe 32 GB; năm ổ SATA 20 GB còn trống được đưa vào pool `tank`:

```text
	NAME                                      STATE     READ WRITE CKSUM
	tank                                      ONLINE       0     0     0
	  raidz1-0                                ONLINE       0     0     0
	    ba549473-5849-4cbe-8918-70603552c6de  ONLINE       0     0     0
	    f9e22984-cd5a-49fa-9872-4af53cdfb5f9  ONLINE       0     0     0
	    aa24f2f0-f036-4a8e-9e36-606d96bd25d8  ONLINE       0     0     0
	    444705fb-8bc7-40aa-9293-58b6e9d30053  ONLINE       0     0     0
	spares
	  8d892b7c-67a9-408d-9d7f-08c77a197a1c    AVAIL
errors: No known data errors

NAME   SIZE  ALLOC   FREE  ...  HEALTH
tank    79G  12.9M  79.0G  ...  ONLINE

NAME                 TYPE         USED  AVAIL  VOLSIZE  MOUNTPOINT
tank/lab02           filesystem   872K  55.6G        -  /mnt/tank/lab02
tank/lab02/02_block  volume       430K  55.6G      10G  -
tank/lab02/02_nfs    filesystem   145K  55.6G        -  /mnt/tank/lab02/02_nfs
tank/lab02/02_smb    filesystem   145K  55.6G        -  /mnt/tank/lab02/02_smb
```

![Hình 2: Dashboard TrueNAS](../images/truenas-dashboard.png)

*Hình 2: Dashboard của TrueNAS SCALE 25.10.0.*

![Hình 3: Ổ đĩa](../images/truenas-disks.png)

*Hình 3: Sáu ổ đĩa ảo: sda–sde (5 × 20 GiB) thuộc `tank`, nvme0n1 (32 GiB) thuộc `boot-pool`.*

![Hình 4: Storage dashboard](../images/truenas-pool.png)

*Hình 4: Pool `tank`: 1 × RAIDZ1 (4 ổ, 20 GiB), 1 spare, 55,62 GiB dùng được, trạng thái online, không có lỗi.*

![Hình 5: VDEV](../images/truenas-vdevs.png)

*Hình 5: Vdev dữ liệu RAIDZ1 và hot spare `sde`.*

![Hình 6: Dataset](../images/truenas-datasets.png)

*Hình 6: Dataset `tank/lab02/02_smb` (SMB), `02_nfs` (NFS) và zvol `02_block` (iSCSI).*

![Hình 7: Share](../images/truenas-shares.png)

*Hình 7: SMB share `02_smb`, NFS share `/mnt/tank/lab02/02_nfs` và iSCSI target `02-block` (alias `02_block`), cả ba dịch vụ đều RUNNING.*

![Hình 8: iSCSI target](../images/truenas-iscsi.png)

*Hình 8: Target `02-block`: portal group 1, initiator group 1 (mọi initiator), LUN 0 = extent `02_block` trên `zvol/tank/lab02/02_block`.*

![Hình 9: File và phiên kết nối nhìn từ TrueNAS](../images/truenas-files.png)

*Hình 9: Shell của TrueNAS sau khi chép: các file do Linux (NFS) và Windows (SMB) ghi vào, trạng thái pool, và phiên iSCSI từ `iqn.1991-05.com.microsoft:win-vm` tại 192.168.244.32.*

### 4.3 Các VM và SSH

| VM | Hệ điều hành | vCPU / RAM / ổ đĩa | IP |
|---|---|---|---|
| `lab02-linux` | Ubuntu 24.04.5 LTS (`linux-vm`) | 2 / 2 GB / 20 GB | 192.168.244.31 |
| `lab02-windows` | Windows Server 2022 Standard Evaluation (`WIN-VM`) | 2 / 4 GB / 60 GB | 192.168.244.32 |

Trên VM Linux, `openssh-server` lắng nghe ở cổng 22 (host key `SHA256:qXbod7mO+Nq2Py/QIzW4xp+4enT1CcpwbsQGC8X7hEQ`, ED25519). Trên Windows, OpenSSH client có sẵn (`OpenSSH_for_Windows_8.1p1`) đăng nhập bằng một key ED25519 tạo cho user Administrator và được thêm vào `authorized_keys` của user trên Linux:

```text
--- connected over SSH ---
server: linux-vm
user: student
client: 192.168.244.32
ip: 192.168.244.31
os: Ubuntu 24.04.5 LTS
  [OK] SSH from WIN-VM (Windows, client) to 192.168.244.31 (Linux, server) works
```

![Hình 10: SSH từ Windows đến Linux](../images/ssh-windows-to-linux.png)

*Hình 10: Trên console của VM Windows: `WIN-VM` (192.168.244.32) chạy lệnh trên `linux-vm` qua SSH; `SSH_CONNECTION=192.168.244.32 49836 192.168.244.31 22` cho thấy client và server.*

### 4.4 SMB và NFS

**SMB (Windows → `02_smb`).** VM Windows map `\\192.168.244.20\02_smb` thành ổ `S:` với user `labuser` (SMB dialect 3.1.1) và chép file `from-windows-WIN-VM-20261127-231006.txt` (bước 07) và `demo-smb-from-windows.txt` (lúc chụp màn hình).

![Hình 11: Chép file SMB bằng PowerShell](../images/smb-copy.png)

*Hình 11: `net use S:`, `Copy-Item` vào `S:\`, thông tin mapping và các file trên share.*

![Hình 12: SMB share trong File Explorer](../images/smb-explorer.png)

*Hình 12: Share `02_smb (\\192.168.244.20) (S:)` trong File Explorer.*

**NFS (Linux → `02_nfs`).** VM Linux mount `192.168.244.20:/mnt/tank/lab02/02_nfs` vào `/mnt/nfs` (NFS 4.2) và chép file `from-linux-linux-vm-20261127-231010.txt` (bước 08) và `demo-nfs-from-linux.txt`.

![Hình 13: Chép file NFS trên Linux](../images/nfs-copy.png)

*Hình 13: Trên `linux-vm` (mở qua SSH từ console Windows): `showmount -e`, `findmnt /mnt/nfs`, lệnh chép file và `df -h /mnt/nfs`.*

Hình 9 cho thấy cả hai nhóm file trong `/mnt/tank/lab02/02_smb` (chủ sở hữu `labuser`) và `/mnt/tank/lab02/02_nfs` trên TrueNAS.

### 4.5 iSCSI

iSCSI initiator của Windows (`iqn.1991-05.com.microsoft:win-vm`) discover portal 192.168.244.20:3260 và đăng nhập vào `iqn.2005-10.org.freenas.ctl:02-block` dưới dạng kết nối persistent. LUN xuất hiện là **disk 1, "TrueNAS iSCSI Disk", 10 GB, RAW**; script khởi tạo ổ này theo GPT với một volume NTFS nhãn `02_block` (`F:`) và chép file `iscsi-from-windows-WIN-VM-20261127-231028.txt` vào đó. Trên TrueNAS, `iscsi.global.sessions` liệt kê initiator từ 192.168.244.32 (Hình 9).

![Hình 14: iSCSI trong PowerShell](../images/iscsi-copy.png)

*Hình 14: Phiên iSCSI (connected, persistent), disk 1 (TrueNAS iSCSI Disk, GPT, 10 GB), volume `F:` `02_block` (NTFS) và các file trên đó.*

![Hình 15: iSCSI Initiator](../images/iscsi-initiator.png)

*Hình 15: iSCSI Initiator Properties: target `iqn.2005-10.org.freenas.ctl:02-block` ở trạng thái Connected.*

![Hình 16: Disk Management](../images/iscsi-disk.png)

*Hình 16: Disk Management: Disk 1 (9,98 GB) với volume NTFS `02_block (F:)`.*

### 4.6 Phần không bắt buộc: NFS datastore và vCenter

Không thực hiện. Cả hai đều cần ESXi, mà ESXi không chạy lồng được trên máy này khi Hyper-V / VBS đang bật (§1). Các bước đã được chuẩn bị sẵn trong [`guides/06-optional-esxi-nfs-vcenter.md`](../guides/06-optional-esxi-nfs-vcenter.md) (NFS share `/mnt/tank/lab02/02_esxi`, `esxcli storage nfs add`, một VM trên NFS datastore, VCSA 8.0 U3 "tiny").

## 5. Thảo luận

**Type 2 thay cho type 1.** ESXi là hypervisor type 1, chạy trực tiếp trên phần cứng; Workstation là hypervisor type 2, chạy trên nền Windows. Từ góc nhìn của máy ảo, cả hai đều ảo hoá CPU, bộ nhớ, ổ đĩa và card mạng theo cùng một cách, nên các VM, network và storage trong bài lab này giống hệt như khi chạy trên ESXi. Điều bị mất là lớp quản lý vSphere (vCenter, vMotion, HA, DRS, datastore). Muốn chạy ESXi lồng trong Workstation thì phải chuyển VT-x/EPT vào máy ảo (`vhv.enable`), điều Workstation không làm được khi bản thân Windows đang chạy trên Hyper-V. Datacenter thực tế chạy ESXi trên các server được chứng nhận.

**Shared storage là yếu tố tạo nên cloud.** Ổ đĩa của các VM ở đây là file VMDK cục bộ trên một laptop. Storage cung cấp qua mạng (NFS datastore, iSCSI VMFS) có thể được nhiều host hypervisor cùng mount, và đó là nền tảng của vMotion, HA và DRS (sách, chương 6–7, 9, 12). Ba share SMB/NFS/iSCSI của nhóm minh hoạ ba cách TrueNAS có thể cung cấp loại storage này.

**Bảo mật (các điểm đơn giản hoá trong lab).** NFS được export cho cả subnet với root map thành root; iSCSI target không có CHAP và chấp nhận mọi initiator; thư mục NFS cho mọi người ghi; traffic storage và traffic VM đi chung một mạng. Trong môi trường production, nhóm sẽ giới hạn export cho từng host cụ thể, bật CHAP (hai chiều) và phân quyền theo từng initiator, dùng SMB với tài khoản domain, và tách traffic quản lý, VM và storage ra các VLAN/vSwitch khác nhau. Mật khẩu được sinh mới mỗi lần chạy và không đưa lên Git (`.state/secrets.env`).

**Hạn chế.** Một máy vật lý duy nhất là điểm lỗi đơn (single point of failure) cho toàn bộ "datacenter"; RAID bảo vệ khi một ổ ảo hỏng, nhưng không bảo vệ khi ổ SSD của laptop hỏng. Số liệu hiệu năng đo trên các VM này không mang tính đại diện.

## 6. Kết luận

Nhóm đã xây dựng một private cloud nhỏ trên một laptop: VMware Workstation Pro làm hypervisor, một mạng NAT 192.168.244.0/24, một VM Windows Server 2022 và một VM Ubuntu 24.04, cùng một máy chủ lưu trữ TrueNAS SCALE với năm ổ dữ liệu trong pool RAIDZ1 có hot spare. Windows kết nối đến Linux qua SSH, Windows chép file vào SMB share `02_smb`, Linux chép file vào NFS share `02_nfs`, và Windows dùng iSCSI LUN `02_block` như một ổ NTFS cục bộ. Toàn bộ bài lab, kể cả việc cài ba hệ điều hành, được dựng tự động bằng `scripts/run-all.ps1`; khi các VM đã có sẵn, bước 05–10 (SSH, RAID, các share và ba lần chép file) chạy chưa đến hai phút.

Các vấn đề gặp phải và cách giải quyết:

| Vấn đề | Cách giải quyết |
|---|---|
| Hyper-V / VBS đang bật nên ESXi lồng không chạy được VM | Dùng Workstation làm hypervisor (mục 3 của đề bài); hướng dẫn ESXi vẫn giữ trong thư mục guides |
| Bộ cài TrueNAS không hỗ trợ cấu hình trước | Điều khiển menu dạng text bằng cách gửi phím vào console VNC của VM, có kiểm tra màn hình |
| TrueNAS từ chối tên iSCSI target `02_block` (quy tắc IQN) | Target `02-block` với alias `02_block`; extent và zvol giữ tên `02_block` |
| `run-all.ps1` bị treo sau bước 04: `vmrun start` mở giao diện Workstation và giao diện này kế thừa pipe output của script | `New-LabVm.ps1` nay khởi động `vmrun` bằng `Start-Process`, nên không kế thừa handle nào |
| Laptop bị tắt giữa lúc cài Windows | Mỗi bước bỏ qua phần đã xong; nhóm xoá VM cài dở và chạy tiếp bằng `run-all.ps1 -From 4` |

## Tài liệu tham khảo

1. N. Marshall, M. Brown, G. B. Fritz, R. Johnson. *Mastering VMware vSphere 6.7.* John Wiley & Sons, 2018. Chương 1, 2, 3, 6, 9.
2. Broadcom. *VMware Workstation Pro documentation.* <https://techdocs.broadcom.com/us/en/vmware-cis/desktop-hypervisors/workstation-pro.html>
3. Broadcom. *VMware ESXi Installation and Setup (vSphere 8.0).* <https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere/8-0.html>
4. iXsystems. *TrueNAS SCALE: Installing TrueNAS.* <https://www.truenas.com/docs/scale/gettingstarted/install/>
5. iXsystems. *TrueNAS SCALE: Using an iSCSI Share.* <https://www.truenas.com/docs/scale/shares/iscsi/usingiscsishares/>
6. iXsystems. *TrueNAS SCALE: SMB Shares* và *NFS Shares.* <https://www.truenas.com/docs/scale/shares/>
7. Microsoft. *iSCSI cmdlets* (`New-IscsiTargetPortal`, `Connect-IscsiTarget`). <https://learn.microsoft.com/powershell/module/iscsi/>
