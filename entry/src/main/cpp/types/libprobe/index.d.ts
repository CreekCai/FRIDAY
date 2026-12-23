export const request: () => number;
export const callback: () => number;
export const query: () => number;
export const cancel: () => number;
export const perform: (mode:number,x:number,y:number,win:number,display:number,delta:number,due:number,pilot?:boolean) => number[];
export const captureStart: (mode:number,width:number,height:number,surfaceId:string)=>number;
export const captureStop:()=>number;
export const captureInfo:()=>number[];
export const readCloudFrame:()=>ArrayBuffer;
export const requestDesktop:(display:number,width:number,height:number)=>number;
export const desktopStopCode:()=>number;
export const desktop:(action:string,x:number,y:number,x2:number,y2:number,delta:number,key:string)=>number;


export const prepareScreen:(width:number,height:number,id:number,prime:boolean)=>number;
export const holdScreen:(pause:boolean)=>number;

export const prepareInput:()=>number;
export const parkInput:()=>number;

export const excludeFloatWindows: (ids:number[])=>number;
